require "inflector/core_ext"

# This module declares all methods and macros related to columns in `Lustra::Model`.
module Lustra::Model::HasColumns
  macro included # In Lustra::Model
    macro included # In RealModel
      COLUMNS = {} of Nil => Nil
      # Attributes used when fetch_columns is true.
      getter attributes : Hash(String, ::Lustra::SQL::Any) = {} of String => ::Lustra::SQL::Any

      # Special reinitialization if we detect inheritance (meaning polymorphism)
      macro inherited
        # Reset COLUMNS constants
        COLUMNS = {} of Nil => Nil
        # Subclasses share the parent table and its database settings.
        self.table = \\{{@type.superclass}}.table
        self.schema = \\{{@type.superclass}}.schema
        self.connection = \\{{@type.superclass}}.connection
      end
    end
  end

  # Reset one or multiple columns; resetting sets the current value of the column
  # to the given value, while the `changed?` flag remains false.
  # If you call save on a persisted model, reset columns won't be committed in
  # the UPDATE query.
  def reset(**t : **T) forall T
    # Dev note:
    # ---------
    # The current implementation of reset is overridden on finalize (see below).
    # This method is a placeholder to ensure that we can call `super`
    # in case of inherited (polymorphic) models
  end

  # See `reset(**t : **T)`
  def reset(h : Hash(String, _))
  end

  # See `reset(**t : **T)`
  def reset(h : Hash(Symbol, _))
  end

  # Set one or multiple columns to a specific value
  # These two are equivalent:
  #
  # ```
  # model.set(a: 1)
  # model.a = 1
  # ```
  def set(**t : **T) forall T
    # Dev note:
    # ---------
    # The current implementation of set is overridden on finalize (see below).
    # This method is a placeholder to ensure that we can call `super`
    # in case of inherited (polymorphic) models
  end

  # See `set(**t : **T)`
  def set(h : Hash(String, _))
  end

  # See `set(**t : **T)`
  def set(h : Hash(Symbol, _))
  end

  # Access direct SQL attributes returned by the query used to build the model.
  # Access is read-only, and updating model columns does not change these values.
  #
  # ```
  # model = Model.query.select("MIN(id) AS min_id").first(fetch_columns: true)
  # id = model["min_id"].to_i32
  # ```
  def [](x) : ::Lustra::SQL::Any
    attributes[x]
  end

  # Access direct SQL attributes returned by the query used to build the model,
  # or Nil if not found.
  #
  # Access is read-only, and updating model columns does not change these values.
  # You must set `fetch_columns: true` when fetching the model to access the attributes.
  def []?(x) : ::Lustra::SQL::Any
    attributes[x]?
  end

  # Returns the current hash of the modified values:
  #
  # ```
  # model = Model.query.first!
  # model.update_h # => {}
  # model.first_name = "hello"
  # model.update_h # => { "first_name" => "hello" }
  # model.save!
  # model.update_h # => {}
  # ```
  def update_h
    {} of String => ::Lustra::SQL::Any
  end

  # Returns the model columns as Hash.
  # Calling `to_h` returns only defined columns. Setting the optional `full`
  # parameter to `true` returns all columns and fills undefined columns with nil.
  # Example:
  #
  # ```
  # # Assuming our model has a primary key, a first name and last name and two timestamp columns:
  # model = Model.query.select("first_name, last_name").first!
  # model.to_h             # => { "first_name" => "Johnny", "last_name" => "Walker" }
  # model.to_h(full: true) # => {"id" => nil, "first_name" => "Johnny", "last_name" => "Walker", "created_at" => nil, "updated_at" => nil}
  # ```
  def to_h(full = false)
    {} of String => ::Lustra::SQL::Any
  end

  private def column_to_db(column_name : String, value) : ::Lustra::SQL::Any
    case value
    when ::Lustra::SQL::Any
      value
    else
      raise "Cannot convert column #{column_name} to a database value"
    end
  end

  # Bind a column to the model.
  #
  # Simple example:
  #
  # ```
  # class MyModel
  #   include Lustra::Model
  #
  #   column some_id : Int32, primary: true
  #   column nullable_column : String?
  # end
  # ```
  # A `Bool` or `Bool?` column also gets a predicate method: `column active : Bool`
  # defines `active?`. An existing method with this name is kept.
  #
  # options:
  #
  # * `primary : Bool`: Let Lustra ORM know which column is the primary key.
  # Currently compound primary key are not compatible with Lustra ORM.
  #
  # * `converter : Class | Module`: Use this class to convert the data from the
  # SQL. This class must possess the class methods
  # `to_column(::Lustra::SQL::Any) : T` and `to_db(T) : ::Lustra::SQL::Any`
  # with `T` the type of the column.
  #
  # * `column_name : String`: If the name of the column in the model doesn't fit the name of the
  #   column in the SQL, you can use the parameter `column_name` to tell Lustra about
  #   which db column is linked to current field.
  #
  # * `presence : Bool (default = true)`: Use this option to let know Lustra that
  #   your column is not nullable but with default value generated by the database
  #   on insert (e.g. serial)
  # During validation before saving, the presence will not be checked on this field
  #   and Lustra will try to insert without the field value.
  #
  # * `mass_assign : Bool (default = true)`: Use this option to turn on/ off mass assignment
  #   when instantiating or updating a new model from json through `.from_json` methods from
  #   the `Lustra::Model::JSONDeserialize` module.
  #
  macro column(name, primary = false, converter = nil, column_name = nil, presence = true, mass_assign = true)
    {% _type = name.type %}
    {%
      unless converter
        if _type.is_a?(Path)
          if _type.resolve.stringify =~ /\(/
            converter = _type.stringify
          else
            converter = _type.resolve.stringify
          end
        elsif _type.is_a?(Generic) # Union?
          if _type.name.stringify == "::Union"
            converter = (_type.type_vars.map(&.resolve).map(&.stringify).sort.reject { |x| x == "Nil" || x == "::Nil" }.join("")).id.stringify
          else
            converter = _type.resolve.stringify
          end
        elsif _type.is_a?(Union)
          converter = (_type.types.map(&.resolve).map(&.stringify).sort.reject { |x| x == "Nil" || x == "::Nil" }.join("")).id.stringify
        else
          raise "Unknown: #{_type}, #{_type.class}"
        end
      end
    %}

    {%
      db_column_name = column_name == nil ? name.var : column_name.id

      COLUMNS["#{db_column_name.id}"] = {
        type:                  _type,
        primary:               primary,
        converter:             converter,
        db_column_name:        "#{db_column_name.id}",
        crystal_variable_name: name.var,
        presence:              presence,
        mass_assign:           mass_assign,
      }
    %}
  end

  # :nodoc:
  # Generate `set` or `reset`, which pass each given value to `column_method` of its column.
  macro __generate_column_writer__(name, column_method)
    def {{ name }}(**t : **T) forall T
      super

      \{% for name, typ in T %}
        \{% if settings = COLUMNS["#{name}"] %}
          @\{{ settings[:crystal_variable_name] }}_column.{{ column_method.id }}(t[:\{{ name }}])
        \{% else %}
          \{% if !@type.has_method?("#{name}=") %}
            \{% raise "Cannot find the column `#{name}` of the model `#{@type}`" %}
          \{% end %}
          self.\{{ name }} = t[:\{{ name }}]
        \{% end %}
      \{% end %}

      self
    end

    def {{ name }}(t : NamedTuple)
      {{ name }}(**t)
    end

    {% for key_type in [Symbol, String] %}
      def {{ name }}(h : Hash({{ key_type }}, _))
        super

        {% for db_column_name, settings in COLUMNS %}
          {% key = key_type.stringify == "Symbol" ? db_column_name.id.symbolize : db_column_name %}
          v = h.fetch({{ key }}) { Lustra::Model::Column::UNKNOWN }
          @{{ settings[:crystal_variable_name] }}_column.{{ column_method.id }}(v) unless v.is_a?(Lustra::Model::Column::UnknownClass)
        {% end %}

        self
      end
    {% end %}

    def {{ name }}(from_json : JSON::Any)
      {{ name }}(from_json.as_h)
    end
  end

  # :nodoc:
  # Used internally to gather the columns
  macro __generate_columns__
    {% for db_column_name, settings in COLUMNS %}
      {% type = settings[:type] %}

      {% var_name = settings[:crystal_variable_name] %}
      {% db_name = settings[:db_column_name] %}

      {% has_db_default = !settings[:presence] %}
      {% converter = Lustra::Model::Converter::CONVERTERS[settings[:converter]] %}
      {% if converter == nil %}
        {% raise "No converter found for `#{settings[:converter].id}`.\n" +
                 "The type is probably not supported natively by Lustra.\n" +
                 "Please refer to the manual to create a custom converter.\n" +
                 "If this errors appears when settings belongs_to relation, ensure than `foreign_key_type` is set to\n" +
                 "not nilable type (e.g. Int32 instead of Int32?). Lustra will use the nilable parameter of the model instead." %}
      {% end %}

      @{{ var_name }}_column : Lustra::Model::Column({{ type }}, {{ converter }}) =
        Lustra::Model::Column({{ type }}, {{ converter }}).new(
          {{ db_name }},
          has_db_default: {{ has_db_default }}
        )

      # Returns the column object used to manage `{{ var_name }}` field
      #
      # See `Lustra::Model::Column`
      def {{ var_name }}_column : Lustra::Model::Column({{ type }}, {{ converter }})
        @{{ var_name }}_column
      end

      # Returns the value of `{{ var_name }}` column or throw an exception if the column is not defined.
      def {{ var_name }} : {{ type }}
        @{{ var_name }}_column.value
      end

      # Setter for `{{ var_name }}` column.
      def {{ var_name }}=(x : {{ type }})
        @{{ var_name }}_column.value = x
      end

      {% if type.resolve.union_types.reject { |t| t == Nil } == [Bool] && !@type.has_method?("#{var_name}?") %}
        # Returns `true` if the value of the `{{ var_name }}` column is `true`, and `false` if it is `false` or `nil`.
        def {{ var_name }}? : Bool
          @{{ var_name }}_column.value == true
        end
      {% end %}

      {% if settings[:primary] %}
        # :nodoc:
        class_property __pkey__ : String = "{{ var_name }}"

        # :nodoc:
        def __pkey__
          @{{ var_name }}_column.value
        end

        # :nodoc:
        def __pkey_column__
          @{{ var_name }}_column
        end
      {% end %}
    {% end %}

    __generate_column_writer__(reset, "reset_convert")
    __generate_column_writer__(set, "convert=")

    private def column_to_db(column_name : String, value) : ::Lustra::SQL::Any
      case column_name
      {% for name, settings in COLUMNS %}
        when {{ settings[:db_column_name] }}
          {% converter = Lustra::Model::Converter::CONVERTERS[settings[:converter]] %}
          {{ converter }}.to_db({{ converter }}.to_column(value))
      {% end %}
      else
        super
      end
    end

    # Generate the hash for an update request (like during save).
    def update_h : Hash(String, ::Lustra::SQL::Any)
      o = super

      {% for name, settings in COLUMNS %}
        {% column = "@#{settings[:crystal_variable_name]}_column".id %}

        if {{ column }}.defined? && {{ column }}.changed?
          o[{{ settings[:db_column_name] }}] = {{ column }}.to_sql_value
        end
      {% end %}

      o
    end

    # set flavors

    # For each column, ensure the column has presence information when needed.
    #
    # This method is called on validation.
    def validate_fields_presence
      # It should have only zero (non-polymorphic) or
      # one (polymorphic) ancestor inheriting from Lustra::Model
      {% for ancestors in @type.ancestors %}{% if ancestors < Lustra::Model %}
        super
      {% end %}{% end %}

      {% for name, settings in COLUMNS %}
        unless persisted?
          if @{{ settings[:crystal_variable_name] }}_column.failed_to_be_present?
            add_error({{ settings[:crystal_variable_name].stringify }}, "must be present")
          end
        end
      {% end %}
    end

    {% has_model_parent = @type.ancestors.any? { |ancestor| ancestor < Lustra::Model } %}

    private def register_save_rollback(connection)
      {% if has_model_parent %}
        super
      {% end %}
      was_persisted = @persisted
      previous_saved_changes = @saved_changes
      saved_associations = built_associations.transform_values(&.dup) if has_built_associations?
      {% for name, settings in COLUMNS %}
        saved_{{ settings[:crystal_variable_name] }}_column = @{{ settings[:crystal_variable_name] }}_column.dup
      {% end %}
      {% for name, settings in RELATIONS %}
        {% if settings[:relation_type] == :belongs_to %}
          pending_{{ name }} = @_bt_pending_{{ name }}
          cached_{{ name }} = @_cached_{{ name }}
        {% end %}
      {% end %}

      connection._save_rollbacks << ->{
        @persisted = was_persisted
        @saved_changes = previous_saved_changes
        if saved_associations
          @built_associations = saved_associations
        else
          clear_built_associations
        end
        {% for name, settings in COLUMNS %}
          @{{ settings[:crystal_variable_name] }}_column = saved_{{ settings[:crystal_variable_name] }}_column
        {% end %}
        {% for name, settings in RELATIONS %}
          {% if settings[:relation_type] == :belongs_to %}
            @_bt_pending_{{ name }} = pending_{{ name }}
            @_cached_{{ name }} = cached_{{ name }}
          {% end %}
        {% end %}
        nil
      }
    end

    # Reset the `changed?` flag on all columns
    #
    # The model behaves as if it is no longer dirty, and calling save would apply
    # no changes.
    #
    # Returns `self`
    def clear_change_flags
      {% if has_model_parent %}
        super
      {% end %}
      {% for name, settings in COLUMNS %}
        @{{ settings[:crystal_variable_name] }}_column.clear_change_flag
      {% end %}

      self
    end

    # Returns a hash of all changed attributes with their [old_value, new_value].
    #
    # ```
    # user.email = "new@test.com"
    # user.first_name = "John"
    # user.changes  # => {"email" => ["old@test.com", "new@test.com"], "first_name" => [nil, "John"]}
    # ```
    #
    # The old value is `nil` for a new record. A persisted model leaves out a column that
    # the query did not select, because its old value is not known.
    def changes : Hash(String, Tuple(Lustra::SQL::Any, Lustra::SQL::Any))
      {% if has_model_parent %}
        changes_hash = super
      {% else %}
        changes_hash = {} of String => Tuple(Lustra::SQL::Any, Lustra::SQL::Any)
      {% end %}

      {% for name, settings in COLUMNS %}
        if @{{ settings[:crystal_variable_name] }}_column.changed?
          column = @{{ settings[:crystal_variable_name] }}_column
          old_val = column.old_value

          if !old_val.is_a?(Lustra::Model::Column::UnknownClass)
            changes_hash[{{ settings[:db_column_name] }}] = {column.change_value(old_val), column.change_value(column.value)}
          elsif !persisted?
            changes_hash[{{ settings[:db_column_name] }}] = {nil.as(Lustra::SQL::Any), column.change_value(column.value)}
          end
        end
      {% end %}

      changes_hash
    end

    # Returns an array of names of all changed attributes.
    #
    # ```
    # user.email = "new@test.com"
    # user.first_name = "John"
    # user.changed  # => ["email", "first_name"]
    # ```
    def changed : Array(String)
      {% if has_model_parent %}
        changed_attrs = super
      {% else %}
        changed_attrs = [] of String
      {% end %}

      {% for name, settings in COLUMNS %}
        if @{{ settings[:crystal_variable_name] }}_column.changed?
          changed_attrs << {{ settings[:db_column_name] }}
        end
      {% end %}

      changed_attrs
    end

    # Return a hash version of the columns of this model.
    def to_h(full = false) : Hash(String, ::Lustra::SQL::Any)
      out = super

      {% for name, settings in COLUMNS %}
        if full || @{{ settings[:crystal_variable_name] }}_column.defined?
          out[{{ settings[:db_column_name] }}] = @{{ settings[:crystal_variable_name] }}_column.to_sql_value(nil)
        end
      {% end %}

      out
    end

    def to_json(emit_nulls : Bool = false)
      JSON.build { |json| to_json(json, emit_nulls) }
    end

    def to_json(json, emit_nulls = false)
      json.object do
        {% for name, settings in COLUMNS %}
          if emit_nulls || @{{ settings[:crystal_variable_name] }}_column.defined?
            json.field {{ settings[:db_column_name] }} do
              @{{ settings[:crystal_variable_name] }}_column.value(nil).to_json(json)
            end
          end
        {% end %}
      end
    end

    # Return `true` if the model is dirty (e.g. one or more fields
    #   have been changed.). Return `false` otherwise.
    def changed?
      {% if has_model_parent %}
        return true if super
      {% end %}
      {% for name, settings in COLUMNS %}
        return true if @{{ settings[:crystal_variable_name] }}_column.changed?
      {% end %}

      return false
    end

    # Return `true` when the model is new or has changed columns and therefore
    # requires an insert or update to persist its current state.
    def modified?
      !persisted? || changed?
    end
  end
end
