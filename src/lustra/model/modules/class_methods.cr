module Lustra::Model::ClassMethods
  alias OnDuplicate = Symbol | Lustra::Expression::UnsafeSql

  macro included # When included into Model
    macro included # When included into final Model
      # :nodoc:
      # A child model can reference this parent through multiple foreign keys.
      COUNTER_CACHES = {} of String => Set(Tuple(String, String?))

      # Register a counter cache for this model using model class
      def self.register_counter_cache(association_model : Class, counter_column : String?, foreign_key : String)
        counters = COUNTER_CACHES[association_model.name] ||= Set(Tuple(String, String?)).new
        counters << {foreign_key, counter_column}
      end

      # :nodoc:
      def self.__check_counter_connection!(child)
        return if connection == child.connection

        raise Lustra::SQL::OperationNotPermittedError.new(
          "Counter cache requires #{self.name} (#{connection}) and #{child.name} (#{child.connection}) to use the same connection."
        )
      end

      macro inherited #Polymorphism
        macro finished
          __generate_model__
        end
      end

      macro finished
        __generate_model__
      end

      # Return the table name configured for this model.
      # By convention, the class name defaults to the pluralized, underscored
      # string form of the model name.
      # Example:
      #
      # ```
      # MyModel => "my_models"
      # Person => "people"
      # Project::Info => "project_infos"
      # ```
      #
      # The property can be updated at initialization to a custom table name:
      #
      # ```
      # class MyModel
      #   include Lustra::Model
      #
      #   self.table = "another_table_name"
      # end
      # MyModel.query.to_sql # SELECT * FROM "another_table_name"
      # ```
      class_property table : Lustra::SQL::Symbolic = self.name.underscore.gsub(/::/, "_").pluralize

      # Define the current PostgreSQL schema. The value is `nil` by default,
      # which means no schema is specified during querying, so PostgreSQL uses
      # "public".
      #
      # This property can be redefined on initialization. Example:
      #
      # ```
      # class MyModel
      #   include Lustra::Model
      #
      #   self.schema = "my_schema"
      # end
      # MyModel.query.to_sql # SELECT * FROM "my_schema"."my_models"
      # ```
      class_property schema : Lustra::SQL::Symbolic? = nil

      # Return the fully qualified and escaped name for this table.
      # Add schema if schema is different from 'public' (default schema).
      #
      # ex: "schema"."table"
      def self.full_table_name
        if s = schema
          {schema, table}.map { |x| Lustra::SQL.escape(x.to_s) }.join(".")
        else
          # Default schema
          Lustra::SQL.escape(table)
        end
      end

      class_property __pkey__ : String = "id"

      # :nodoc:
      # Resolve the collection element type after all subclasses are known.
      macro __generate_model__
        # :doc:
        # {{ @type }}::Collection
        #
        # This is the object managing a `SELECT` request.
        # A new collection is created by calling `{{ @type }}.query`.
        #
        # Collections are mutable, and refining the SQL mutates the collection.
        # You may want to copy the collection by calling `dup`
        #
        # See `Lustra::Model::CollectionBase`
        class Collection < Lustra::Model::CollectionBase(\\{{@type}})
          include DefaultScope
        end

        # :nodoc:
        def self.__build_query__(*, scoped : Bool)
          query = Collection.new.use_connection(connection).from(full_table_name)
          query.__apply_default_scope__ if scoped && query.responds_to?(:__apply_default_scope__)
          \\{% if POLYMORPHISM_SETTINGS[:through] && !@type.abstract? %}
            query.where { \\{{ POLYMORPHISM_SETTINGS[:through].id }} == self.name }
          \\{% end %}
          query
        end

        __generate_relations__
        __generate_columns__
        __register_factory__
      end

      # Return a new query `SELECT * FROM [my_model_table]`. It can be refined after that.
      # Automatically applies default_scope if defined.
      def self.query
        __build_query__(scoped: true)
      end

      # Return an empty, chainable collection (Rails-like `.none`).
      # Useful for conditional branches where no records should be returned
      # while keeping query chaining intact.
      #
      # ```
      # User.none.where { active == true }.count # => 0
      # ```
      def self.none
        query.none
      end

      # Returns a model using primary key equality
      # Returns `nil` if not found.
      def self.find(x)
        query.find(x)
      end

      # Find multiple models by an array of primary keys.
      # Returns an array of models (may be empty if none found).
      #
      # ```
      # users = User.find([1, 2, 3])
      # users.size # => 0..3 depending on how many were found
      # ```
      def self.find(ids : Array)
        query.find(ids)
      end

      # Returns a model using primary key equality.
      # Raises error if the model is not found.
      def self.find!(x)
        query.find!(x)
      end

      # Find multiple models by an array of primary keys.
      # Raises error if ANY of the IDs are not found.
      #
      # ```
      # users = User.find!([1, 2, 3]) # Raises if any ID is not found
      # ```
      def self.find!(ids : Array)
        query.find!(ids)
      end

      # Find a model by column values. Returns `nil` if not found.
      # This is an alias for `query.find(**tuple)` with better naming.
      #
      # ```
      # user = User.find_by(email: "test@example.com")
      # user = User.find_by(first_name: "John", last_name: "Doe")
      # ```
      def self.find_by(**tuple)
        query.find_by(**tuple)
      end

      # :ditto:
      def self.find_by(tuple : NamedTuple)
        query.find_by(tuple)
      end

      # Find a model by column values. Raises error if not found.
      # This is an alias for `query.find!(**tuple)` with better naming.
      #
      # ```
      # user = User.find_by!(email: "test@example.com")
      # ```
      def self.find_by!(**tuple)
        query.find_by!(**tuple)
      end

      # :ditto:
      def self.find_by!(tuple : NamedTuple)
        query.find_by!(tuple)
      end

      # Build a new empty model and fill the columns using the NamedTuple in argument.
      #
      # Returns the new model
      def self.build(**tuple : **T) forall T
        \\{% if T.size > 0 %}
          self.new(tuple)
        \\{% else %}
          self.new
        \\{% end %}
      end

      # :ditto:
      def self.build(**tuple)
        build(**tuple) { }
      end

      # :ditto:
      def self.build(**tuple, &block)
        r = build(**tuple)

        yield(r)

        r
      end

      # :ditto:
      def self.build(x : NamedTuple) : self
        build(**x) { }
      end

      # :ditto:
      def self.build(x : NamedTuple, &block : self -> Nil) : self
        build(**x, &block)
      end

      # Build and new model and save it. Returns the model.
      #
      # The model may not be saved due to validation failure;
      # check the returned model `errors?` and `persisted?` flags.
      def self.create(**tuple, &block : self -> Nil) : self
        r = build(**tuple) do |mdl|
          yield(mdl)
        end

        r.save

        r
      end

      # :ditto:
      def self.create(**tuple) : self
        create(**tuple) { }
      end

      # :ditto:
      def self.create(x : NamedTuple) : self
        create(**x) { }
      end

      # :ditto:
      def self.create(x : NamedTuple, &block : self -> Nil) : self
        create(**x, &block)
      end

      # Build and new model and save it. Returns the model.
      #
      # Returns the newly inserted model
      # Raises an exception if validation failed during the saving process.
      def self.create!(**tuple, &block : self -> Nil) : self
        r = build(**tuple) do |mdl|
          yield(mdl)
        end

        r.save!

        r
      end

      # :ditto:
      def self.create!(**tuple) : self
        create!(**tuple) { }
      end

      # :ditto:
      def self.create!(x : NamedTuple) : self
        create!(**x) { }
      end

      # :ditto:
      def self.create!(x : NamedTuple, &block : self -> Nil) : self
        create!(**x, &block)
      end

      # Insert one row with one SQL statement.
      #
      # This bypasses model instantiation, validations, and callbacks.
      # Supply timestamps in the row or use database defaults.
      # Returns the number of rows affected.
      def self.insert(row : NamedTuple, unique_by = nil) : Int64
        insert_all([row], unique_by: unique_by)
      end

      # Insert one row and return selected columns as a typed tuple.
      def self.insert(row : NamedTuple, *, returning : T, unique_by = nil) forall T
        insert_all([row], returning: returning, unique_by: unique_by).first?
      end

      # Insert many rows with one SQL statement.
      #
      # This bypasses model instantiation, validations, and callbacks.
      # Supply timestamps in each row or use database defaults.
      #
      # By default, duplicate rows are skipped by any unique index PostgreSQL
      # reports during `ON CONFLICT DO NOTHING`.
      def self.insert_all(rows : Array(NamedTuple), unique_by = nil) : Int64
        return 0_i64 if rows.empty?

        __insert_all_query(rows, unique_by).execute_and_count(@@connection)
      end

      # Insert many rows and return selected columns as typed tuples.
      def self.insert_all(rows : Array(NamedTuple), *, returning : T, unique_by = nil) forall T
        return Lustra::SQL::Query::Returning.empty_result(returning) if rows.empty?

        __insert_all_query(rows, unique_by).execute_returning(returning, @@connection)
      end

      # Insert or update a single row by conflict target.
      #
      # This bypasses validations and callbacks, like Rails' `upsert`.
      # Use `save` with an `on_conflict` block when lifecycle hooks are needed.
      #
      # Pass `Lustra::SQL.unsafe` to `on_duplicate` for a custom `SET` clause.
      # Use `update_only` with `on_duplicate: :update` only. Each selected column
      # must be present in every input row. An explicit nil counts as a value.
      # Returns the number of rows affected.
      #
      # Pass a column name, an array or a tuple to `unique_by`. It defaults to the primary key.
      #
      # ```
      # Model.upsert({tenant_id: 1, slug: "intro", title: "Intro"}, unique_by: {:tenant_id, :slug})
      # ```
      def self.upsert(
        row : NamedTuple,
        unique_by : Lustra::SQL::Symbolic | Array(Lustra::SQL::Symbolic) | Tuple = __pkey__,
        on_duplicate : Lustra::Model::ClassMethods::OnDuplicate = :update,
        update_only : Enumerable(Lustra::SQL::Symbolic)? = nil,
      ) : Int64
        upsert_all([row], unique_by, on_duplicate, update_only)
      end

      # Return the selected columns as a typed tuple, or nil if the row was skipped.
      def self.upsert(
        row : NamedTuple,
        unique_by : Lustra::SQL::Symbolic | Array(Lustra::SQL::Symbolic) | Tuple = __pkey__,
        *,
        returning : T,
        on_duplicate : Lustra::Model::ClassMethods::OnDuplicate = :update,
        update_only : Enumerable(Lustra::SQL::Symbolic)? = nil,
      ) forall T
        upsert_all([row], unique_by, returning: returning, on_duplicate: on_duplicate, update_only: update_only).first?
      end

      # Insert or update many rows and return the number of rows affected.
      def self.upsert_all(
        rows : Array(NamedTuple),
        unique_by : Lustra::SQL::Symbolic | Array(Lustra::SQL::Symbolic) | Tuple = __pkey__,
        on_duplicate : Lustra::Model::ClassMethods::OnDuplicate = :update,
        update_only : Enumerable(Lustra::SQL::Symbolic)? = nil,
      ) : Int64
        return 0_i64 if rows.empty?

        __upsert_all_query(rows, unique_by, on_duplicate, update_only).execute_and_count(@@connection)
      end

      # Insert or update many rows and return selected columns as typed tuples.
      def self.upsert_all(
        rows : Array(NamedTuple),
        unique_by : Lustra::SQL::Symbolic | Array(Lustra::SQL::Symbolic) | Tuple = __pkey__,
        *,
        returning : T,
        on_duplicate : Lustra::Model::ClassMethods::OnDuplicate = :update,
        update_only : Enumerable(Lustra::SQL::Symbolic)? = nil,
      ) forall T
        return Lustra::SQL::Query::Returning.empty_result(returning) if rows.empty?

        __upsert_all_query(rows, unique_by, on_duplicate, update_only).execute_returning(returning, @@connection)
      end

      private def self.__upsert_all_query(rows : Array(NamedTuple), unique_by, on_duplicate : Lustra::Model::ClassMethods::OnDuplicate, update_only)
        conflict_columns = __upsert_column_names(unique_by)
        if conflict_columns.empty? || conflict_columns.any?(&.blank?)
          raise ArgumentError.new("unique_by requires a nonempty conflict target.")
        end
        if update_only && on_duplicate != :update
          raise ArgumentError.new("update_only and conflict actions other than :update are mutually exclusive.")
        end

        selected = __upsert_column_names(update_only || rows.first.keys)
        insert_rows = rows.map do |row|
          supplied = row.to_h.transform_keys { |key| __upsert_column_name(key.to_s) }
          if supplied.size != row.size
            raise ArgumentError.new("An upsert row cannot supply the same column twice.")
          end
          if update_only
            selected.each do |column|
              unless supplied.has_key?(column)
                raise ArgumentError.new("Every upsert row must supply update_only column '#{column}'.")
              end
            end
          end

          values = new(supplied).to_h
          supplied.each_key do |column|
            raise ArgumentError.new("Unknown upsert column '#{column}'.") unless values.has_key?(column)
          end
          values
        end

        query =
          Lustra::SQL
            .insert_into(self.full_table_name, insert_rows)
            .on_conflict(__upsert_conflict_target(conflict_columns))

        case on_duplicate
        when :skip
          query.do_nothing
        when :update
          update_columns = selected - conflict_columns
          if update_columns.empty?
            query.do_nothing
          else
            query.do_update do |update|
              update.set(update_columns.join(", ") do |column|
                escaped = Lustra::SQL.escape(column)
                "#{escaped} = excluded.#{escaped}"
              end)
            end
          end
        when Lustra::Expression::UnsafeSql
          query.do_update do |update|
            update.set(on_duplicate.to_sql)
          end
        else
          raise ArgumentError.new("Unsupported on_duplicate value: #{on_duplicate}. Use :update, :skip, or Lustra::SQL.unsafe.")
        end

        query
      end

      private def self.__upsert_column_names(column : Lustra::SQL::Symbolic) : Array(String)
        [__upsert_column_name(column.to_s)]
      end

      private def self.__upsert_column_names(columns) : Array(String)
        names = [] of String
        columns.each { |column| names << __upsert_column_name(column.to_s) }
        names
      end

      private def self.__upsert_column_name(name : String) : String
        \\{% for db_name, settings in COLUMNS %}
          \\{% if settings[:crystal_variable_name].stringify != db_name %}
            return \\{{ db_name }} if name == \\{{ settings[:crystal_variable_name].stringify }}
          \\{% end %}
        \\{% end %}
        name
      end

      private def self.__upsert_conflict_target(columns : Array(String)) : String
        "(" + columns.join(", ") { |column| Lustra::SQL.escape(column) } + ")"
      end

      private def self.__insert_all_query(rows : Array(NamedTuple), unique_by)
        Lustra::SQL
          .insert_into(self.full_table_name)
          .values(rows)
          .on_conflict(__insert_all_conflict_target(unique_by))
          .do_nothing
      end

      private def self.__insert_all_conflict_target(unique_by : Nil)
        true
      end

      private def self.__insert_all_conflict_target(unique_by : Symbol | String)
        __upsert_conflict_target([unique_by.to_s])
      end

      private def self.__insert_all_conflict_target(unique_by : Array(Lustra::SQL::Symbolic))
        __upsert_conflict_target(unique_by.map(&.to_s))
      end

      private def self.__insert_all_conflict_target(unique_by : Tuple)
        __upsert_conflict_target(unique_by.to_a.map(&.to_s))
      end

      # Reset counter cache columns to their correct values.
      # This is useful when counter caches become out of sync due to direct SQL operations.
      #
      # Example:
      # ```
      # User.reset_counters(user.id, Post)
      # User.reset_counters(user.id, Post, Comment)
      # ```
      def self.reset_counters(id, *counter_models)
        # Models can share a table and inherit the same counter association.
        sources = {} of Tuple(String, String, String) => Hash(String, Set(String))?
        counter_models.each do |counter_model|
          unless counters = COUNTER_CACHES[counter_model.name]?
            raise "Counter cache for #{counter_model.name} not found for #{self.name}"
          end
          __check_counter_connection!(counter_model)

          counters.each do |foreign_key, counter_column|
            column = counter_column || "#{counter_model.table}_count"
            source = {counter_model.full_table_name, foreign_key, column}
            unless counter_model.responds_to?(:__counter_types__)
              # An untyped model already counts every row in this source.
              sources[source] = nil
              next
            end

            filters = sources.fetch(source) { {} of String => Set(String) }
            next unless filters

            discriminator, types = counter_model.__counter_types__ do |name|
              COUNTER_CACHES[name]?.try(&.any? do |key, target|
                key == foreign_key && (target || "#{counter_model.table}_count") == column
              end)
            end
            (filters[discriminator] ||= Set(String).new).concat(types)
            sources[source] = filters
          end
        end

        counts = Hash(String, Int64).new(0_i64)
        sources.each do |(table, foreign_key, column), filters|
          query =
            Lustra::SQL
              .select("COUNT(*)")
              .from(table)
              .where { var(foreign_key) == id }
              .use_connection(@@connection)

          if filters
            query.where do
              filters.map { |key, types| var(key).in?(types.to_a) }.reduce { |left, right| left | right }
            end
          end

          counts[column] += query.scalar(Int64)
        end
        update_counters(id, counts) unless counts.empty?
      end

      private def self.update_counters(id, counters)
        # Direct SQL update, no callbacks
        updates = {} of String => Lustra::SQL::WriteValue
        counters.each { |column, value| updates[column.to_s] = value }

        Lustra::SQL
          .update(full_table_name)
          .set(updates)
          .where { raw(__pkey__) == id }
          .execute(@@connection)
      end

      # Reset counter cache columns
      #
      # Example:
      # ```
      # user = User.find(1)
      # user.reset_counters(Post)
      # user.reset_counters(Post, Comment)
      # ```
      def reset_counters(*counter_models)
        self.class.reset_counters(self.__pkey__, *counter_models)
        # Reload the instance to get the updated counter values
        reload
      end
    end
  end
end
