# This module handles saving models to the database and triggering lifecycle
# callbacks. It is where the actual `:create`, `:update`, `:destroy`, and
# `:save` callbacks are triggered.
#
# Key callback trigger points:
# - `:save` callbacks: triggered for the entire save operation (wraps create/update)
# - `:create` callbacks: triggered when a new record is created
# - `:update` callbacks: triggered when an existing record is updated
# - `:destroy` callbacks: triggered when a record is destroyed
#
# Save callbacks run inside the transaction so a failing after-save callback
# can restore the model state before the transaction rolls back.
module Lustra::Model::HasSaving
  # Default class-wise read_only? method is `false`
  macro included # When included into Model
    macro included # When included into final Model
      class_property? read_only : Bool = false

      # Import a batch of models in one SQL insert query.
      # Each model must be non-persisted.
      # An empty batch returns an empty array without executing a query.
      #
      # `on_conflict` callback can be optionally enabled to manage database
      # constraints.
      #
      # Note: Old models are not modified. This method returns a copy of the
      # models as saved in the database.
      #
      # ## Example:
      #
      # ```
      # users = [User.new(id: 1), User.new(id: 2), User.new(id: 3)]
      # users = User.import(users)
      # ```
      def self.import(array : Enumerable(self), on_conflict : (Lustra::SQL::InsertQuery ->)? = nil)
        __validate_counter_caches!
        array.each do |item|
          raise "One of your model is persisted while calling import" if item.persisted?
        end

        hashes = array.map do |item|
          item.trigger_before_events(:save)
          raise "import: Validation failed for `#{item}`" unless item.valid?
          item.trigger_before_events(:create)
          item.to_h
        end
        return [] of self if hashes.empty?

        query = Lustra::SQL.insert_into(self.full_table_name, hashes).returning("*")
        on_conflict.call(query) if on_conflict

        o = [] of self
        query.fetch(@@connection) do |hash|
          o << Lustra::Model::Factory.build(self.name, hash, persisted: true,
            fetch_columns: false, cache: nil).as(self)
        end

        o.each(&.trigger_after_events(:create))
        o.each(&.trigger_after_events(:save))

        o
      end
    end
  end

  getter? persisted : Bool

  @saved_changes : Hash(String, Tuple(Lustra::SQL::Any, Lustra::SQL::Any))?

  # Returns the changes that the last successful save wrote, with their [old_value, new_value].
  # Use it after a save, when `changes` is empty again.
  #
  # ```
  # user.first_name = "Jane"
  # user.save!
  # user.saved_changes # => {"first_name" => {"John", "Jane"}}
  # ```
  #
  # It is also available in the `after(:create)`, `after(:update)` and `after(:save)` callbacks.
  # A save without changes and `reload` make it empty. After an insert it contains the assigned
  # columns and the primary key, but not the other defaults of the database.
  def saved_changes : Hash(String, Tuple(Lustra::SQL::Any, Lustra::SQL::Any))
    @saved_changes || {} of String => Tuple(Lustra::SQL::Any, Lustra::SQL::Any)
  end

  # Returns `true` if the last successful save wrote changes.
  def saved_changes? : Bool
    !saved_changes.empty?
  end

  # Returns `true` if the last successful save changed the column.
  #
  # ```
  # after(:save) do |model|
  #   user = model.as(User)
  #   user.send_confirmation if user.saved_change_to_attribute?(:email)
  # end
  # ```
  def saved_change_to_attribute?(name : Symbol | String) : Bool
    saved_changes.has_key?(name.to_s)
  end

  # Save the model. If the model is already persisted, it calls an `UPDATE`
  # query. If the model is not persisted, it calls `INSERT`.
  #
  # Optionally, you can pass a `Proc` to refine the `INSERT` with on conflict
  # resolution functions.
  #
  # Return `false` if validation fails, conflict handling skips the insert,
  # or an update affects no rows. An unsuccessful update keeps pending changes.
  # Return `true` if the model has been saved correctly.
  #
  # Example:
  #
  # ```
  # u = User.new
  # if u.save
  #   puts "User correctly saved !"
  # else
  #   puts "There was a problem during save: "
  #   # do something with `u.errors`
  # end
  # ```
  #
  # ## `on_conflict` optional parameter
  #
  # Example:
  #
  # ```
  # u = User.new id: 123, email: "email@example.com"
  # u.save(-> (qry) { qry.on_conflict.do_update { |u| u.set(email: "email@example.com") } # update
  # ```
  #
  # You may want to use a block for the optional `on_conflict` parameter:
  #
  # ```
  # u = User.new id: 123, email: "email@example.com"
  # u.save do |qry|
  #   qry.on_conflict.do_update { |u| u.set(email: "email@example.com")
  # end
  # ```
  #
  # If conflict handling skips the insert (for example, `DO NOTHING`), returns
  # `false` and leaves the model unpersisted with its pending attributes.
  # Successful-create and successful-save callbacks are not run.
  #
  def save(on_conflict : (Lustra::SQL::InsertQuery ->)? = nil)
    save_record(on_conflict, save_associations: false)
  end

  def save(&block)
    save(on_conflict: block)
  end

  # Raises `Lustra::Model::InvalidError` if validation fails, conflict handling
  # skips the insert, or an update affects no rows.
  # Automatically handles built associations
  def save!(on_conflict : (Lustra::SQL::InsertQuery ->)? = nil)
    raise Lustra::Model::ReadOnlyError.new(self) if self.class.read_only?

    if has_built_associations?
      raise Lustra::Model::InvalidError.new(self) unless save_with_associations(on_conflict)
    else
      raise Lustra::Model::InvalidError.new(self) unless save(on_conflict)
    end

    self
  end

  # Pass the `on_conflict` optional parameter via block.
  def save!(&block : Lustra::SQL::InsertQuery ->)
    save!(block)
  end

  # Save the model along with all built associations
  def save_with_associations(on_conflict : (Lustra::SQL::InsertQuery ->)? = nil)
    save_record(on_conflict, save_associations: true)
  end

  # Set the fields passed as argument and call `save` on the object
  def update(**args)
    set(**args)
    save
  end

  # Set the fields passed as argument and call `save!` on the object
  def update!(**args)
    set(**args)
    save!
  end

  # :nodoc:
  def update(named_tuple : NamedTuple)
    set(named_tuple)
    save
  end

  # :nodoc:
  def update!(named_tuple : NamedTuple)
    set(named_tuple)
    save!
  end

  def reload : self
    reset(self.class.query.where { var("#{self.class.__pkey__}") == __pkey__ }.fetch_first!)

    invalidate_caching

    @attributes.clear
    clear_change_flags
    @saved_changes = nil
    @persisted = true

    self
  end

  # Delete the model from the database WITHOUT running callbacks.
  # Use this for performance when you don't need to trigger callbacks.
  # The deleted model is not persisted anymore and can be saved again.
  #
  # ```
  # user.delete
  # user.persisted? # => false
  # ```
  #
  # Returns `true` if successfully deleted, `false` otherwise.
  def delete
    delete_record(with_counters: false)
  end

  private def delete_record(with_counters : Bool)
    return false unless persisted?

    query =
      Lustra::SQL
        .delete(self.class.full_table_name)
        .where { var(self.class.__pkey__) == __pkey__ }
        .use_connection(@@connection)

    Lustra::SQL::ConnectionPool.with_connection(@@connection) do |cnx|
      deleted = with_counters ? destroy_row(query) : query.execute_and_count > 0
      return false unless deleted

      register_save_rollback(cnx) if cnx._in_transaction?
    end

    @persisted = false
    clear_change_flags

    true
  end

  # Destroy the model from the database WITH callbacks and validations.
  # This is the safe way to delete records as it triggers all `:destroy` callbacks.
  # The destroyed model is not persisted anymore and can be saved again.
  #
  # ```
  # user.destroy    # Triggers before(:destroy) and after(:destroy) callbacks
  # user.persisted? # => false
  # ```
  #
  # Returns `true` if successfully destroyed, `false` otherwise.
  def destroy
    return false unless persisted?

    self.class.__validate_counter_caches!
    with_write_transaction do
      trigger_before_events(:destroy)
      Lustra::SQL.rollback unless delete_record(with_counters: true)
      trigger_after_events(:destroy)
      true
    end
  end

  # Increment a numeric column by a specific amount (default 1) without running validations or callbacks.
  # Updates the database directly and updates the in-memory value.
  #
  # ```
  # user.increment!(:login_count)   # Increment by 1
  # user.increment!(:score, 10)     # Increment by 10
  # user.increment!(:balance, -5.5) # Can use negative values
  # ```
  #
  # Returns `self` for chaining.
  def increment!(column : Symbol | String, by : Number = 1)
    raise "Model must be persisted before incrementing" unless persisted?

    column_name = column.to_s

    # Update database atomically
    escaped_column = Lustra::SQL.escape(column_name)
    updates = {} of String => Lustra::SQL::WriteValue
    updates[column_name] = Lustra::SQL.unsafe("#{escaped_column} + #{Lustra::Expression[by]}")
    result = nil.as(Hash(String, Lustra::SQL::Any)?)

    Lustra::SQL
      .update(self.class.full_table_name)
      .set(updates)
      .where { raw(self.class.__pkey__) == __pkey__ }
      .returning(escaped_column)
      .fetch(@@connection) { |row| result = row }

    # Use this update's value and clear dirty state only for the counter.
    reset(result || raise Lustra::SQL::RecordNotFoundError.new)

    self
  end

  # Increment a numeric column without saving to the database.
  # Only updates the in-memory value. Call `save!` to persist.
  #
  # ```
  # user.increment(:login_count)
  # user.save! # Persist the change
  # ```
  #
  # Returns `self` for chaining.
  def increment(column : Symbol | String, by : Number = 1)
    column_name = column.to_s

    current_value = to_h[column_name]

    # Increment the value
    new_value =
      case current_value
      when Int32   then current_value + by.to_i32
      when Int64   then current_value + by.to_i64
      when Float32 then current_value + by.to_f32
      when Float64 then current_value + by.to_f64
      else
        raise "Column #{column_name} is not a numeric type"
      end

    set({column_name => new_value})
    self
  end

  # Decrement a numeric column by a specific amount (default 1) without running validations or callbacks.
  # Updates the database directly and updates the in-memory value.
  #
  # ```
  # user.decrement!(:attempts_left) # Decrement by 1
  # user.decrement!(:balance, 10.5) # Decrement by 10.5
  # ```
  #
  # Returns `self` for chaining.
  def decrement!(column : Symbol | String, by : Number = 1)
    increment!(column, -by)
  end

  # Decrement a numeric column without saving to the database.
  # Only updates the in-memory value. Call `save!` to persist.
  #
  # ```
  # user.decrement(:attempts_left)
  # user.save! # Persist the change
  # ```
  #
  # Returns `self` for chaining.
  def decrement(column : Symbol | String, by : Number = 1)
    increment(column, -by)
  end

  # Update a single column directly in the database without running validations or callbacks.
  # This is useful for updating columns that don't need validation (like counters, flags, timestamps).
  #
  # ```
  # user.update_column(:login_count, 10)
  # user.update_column(:last_login_at, Time.utc)
  # ```
  #
  # **Warning:** This bypasses:
  # - Validations
  # - Callbacks
  # - Timestamp updates (updated_at will NOT change)
  #
  # Returns `self` for chaining.
  # Raises `Lustra::SQL::RecordNotFoundError` if the update affects no rows.
  def update_column(column : Symbol | String, value)
    column_name = column.to_s
    update_columns_direct({column_name => value})
  end

  # Update multiple columns directly in the database without running validations or callbacks.
  #
  # ```
  # user.update_columns(login_count: 10, last_login_at: Time.utc)
  # user.update_columns({status: "active", verified: true})
  # ```
  #
  # **Warning:** This bypasses:
  # - Validations
  # - Callbacks
  # - Timestamp updates (updated_at will NOT change)
  #
  # Returns `self` for chaining.
  # Raises `Lustra::SQL::RecordNotFoundError` if the update affects no rows.
  def update_columns(**columns)
    update_columns_direct(columns)
  end

  # :ditto:
  def update_columns(columns : NamedTuple)
    update_columns_direct(columns)
  end

  # :ditto:
  def update_columns(columns : Hash(String, _))
    update_columns_direct(columns)
  end

  private def update_columns_direct(columns)
    raise "Model must be persisted before updating columns" unless persisted?

    db_columns = {} of String => Lustra::SQL::Any
    columns.each do |name, value|
      db_columns[name.to_s] = column_to_db(name.to_s, value)
    end

    raise Lustra::SQL::RecordNotFoundError.new if update_row(db_columns).zero?

    # Update in-memory values
    reset(columns)

    self
  end

  private def update_row(columns)
    Lustra::SQL
      .update(self.class.full_table_name)
      .set(columns)
      .where { var(self.class.__pkey__) == __pkey__ }
      .execute_and_count(@@connection)
  end

  private def save_record(on_conflict : (Lustra::SQL::InsertQuery ->)?, save_associations : Bool)
    return false if self.class.read_only?

    self.class.__validate_counter_caches!
    with_write_transaction do |cnx|
      register_save_rollback(cnx)
      trigger_before_events(:save)
      Lustra::SQL.rollback unless valid?

      save_built_associations if save_associations

      if persisted?
        if update_h.empty?
          @saved_changes = nil
        else
          with_triggers(:update) do
            Lustra::SQL.rollback unless save_main_model(on_conflict)
          end
        end
      else
        with_triggers(:create) do
          Lustra::SQL.rollback unless save_main_model(on_conflict)
        end
      end

      handle_through_associations if save_associations

      clear_change_flags
      trigger_after_events(:save)
      clear_built_associations if save_associations
      true
    end
  end

  # A failed save or destroy must preserve earlier writes in the caller's transaction.
  private def with_write_transaction(&)
    connection = self.class.connection
    Lustra::SQL::ConnectionPool.with_connection(connection) do |cnx|
      if cnx._in_transaction?
        success = false
        Lustra::SQL.with_savepoint(connection_name: connection) { success = yield cnx }
        success
      else
        Lustra::SQL.transaction(connection) { yield cnx } || false
      end
    end
  end

  private def save_built_associations
    built_associations.each do |_, models|
      models.each do |model|
        model.save! unless model.persisted?
      end
    end
  end

  private def save_main_model(on_conflict : (Lustra::SQL::InsertQuery ->)? = nil)
    written_changes = changes

    if persisted?
      h = update_h

      if !h.empty? && update_with_counter_cache(h).zero?
        add_error("Update affected no rows")
        return false
      end
    else
      query = Lustra::SQL.insert_into(self.class.full_table_name, to_h).returning("*")
      on_conflict.call(query) if on_conflict
      hash = query.execute(@@connection)
      return false if hash.empty?

      reset(hash)
      @persisted = true

      if self.responds_to?(:__pkey_column__)
        primary_key = self.__pkey_column__
        written_changes[primary_key.name] ||= {nil.as(Lustra::SQL::Any), primary_key.to_sql_value}
      end
    end

    @saved_changes = written_changes
    true
  end

  private def handle_through_associations
    # Handle has_many through relationships after main model is saved
    # This avoids recursion because the main model is already persisted
    built_associations.each do |association_name, models|
      # Call the trigger method on the parent model (self) with the built models
      if self.responds_to?(:__trigger_append_operation_for_association__)
        self.__trigger_append_operation_for_association__(association_name, models)
      end
    end
  end
end
