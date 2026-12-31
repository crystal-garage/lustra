# :nodoc:
module Lustra::Model::Relations::BelongsToMacro
  macro generate(
    self_type,
    method_name,
    relation_type,
    nilable,
    foreign_key,
    primary,
    foreign_key_type,
    touch,
    counter_cache,
    polymorphic = false,
    polymorphic_types = nil,
    polymorphic_type = nil,
  )
    {% foreign_key = foreign_key || method_name.stringify.underscore + "_id" %}
    {% type_key = method_name.stringify.underscore + "_type" %}
    {% fixed_type_key = foreign_key.stringify.gsub(/_id$/, "_type") %}

    {%
      relation_type_nilable =
        if nilable
          "#{relation_type} | Nil".id
        else
          relation_type
        end
    %}

    column {{ foreign_key.id }} : {{ foreign_key_type }}, primary: {{ primary }}, presence: {{ nilable }}
    {% if polymorphic %}
      column {{ type_key.id }} : {{ nilable ? String? : String }}, presence: {{ nilable }}
    {% end %}
    getter _cached_{{ method_name }} : {{ relation_type }}?
    @_bt_pending_{{ method_name }} = false

    private def _bt_check_cached_{{ method_name }}
      if cached = @_cached_{{ method_name }}
        if cached.persisted? && !@_bt_pending_{{ method_name }}
          matches = @{{ foreign_key.id }}_column.value(nil) == cached.__pkey__
          {% if polymorphic %}
            matches &&= @{{ type_key.id }}_column.value(nil) == cached.class.name
          {% elsif polymorphic_type %}
            matches &&= @{{ fixed_type_key.id }}_column.value(nil) == {{ polymorphic_type }}
          {% end %}

          unless matches
            @_cached_{{ method_name }} = nil
            @cache = nil
          end
        elsif !@_bt_pending_{{ method_name }} && cached.same?(@_inverse_parent)
          # The parent was deleted. Saving this record must not insert it again.
          @_cached_{{ method_name }} = nil
        end
      end
    end

    # The parent that returned this record, when the foreign key points to it.
    private def _bt_inverse_{{ method_name }} : {{ relation_type }}?
      {% unless touch %} # A touch reloads the parent, which would discard its unsaved changes.
        parent = @_inverse_parent
        # Crystal does not narrow a module type to a union in one check.
        return unless {{ (polymorphic_types || [relation_type]).map { |type| "parent.is_a?(#{type})" }.join(" || ").id }}
        return unless parent.persisted?
        return if @cache.try(&.active?("{{ method_name }}"))

        parent_key = parent.__pkey_column__.value(nil)
        return if parent_key.nil? || @{{ foreign_key.id }}_column.value(nil) != parent_key
        {% if polymorphic %}
          return if @{{ type_key.id }}_column.value(nil) != parent.class.name
        {% elsif polymorphic_type %}
          return if @{{ fixed_type_key.id }}_column.value(nil) != {{ polymorphic_type }}
        {% end %}

        parent
      {% end %}
    end

    # The method {{ method_name }} is a `belongs_to` relation to {{ relation_type }}
    def {{ method_name }} : {{ relation_type_nilable }}
      _bt_check_cached_{{ method_name }}
      if cached = (@_cached_{{ method_name }} ||= _bt_inverse_{{ method_name }})
        cached
      else
        cache = @cache

        {% if polymorphic %}
          @_cached_{{ method_name }} =
            case self.{{ type_key.id }}
            {% for target_type in polymorphic_types %}
              {%
                target_type_name = target_type.stringify
                target_type_name = target_type_name[2..] if target_type_name.starts_with?("::")
                if !target_type_name.includes?("::") && self_type.stringify.includes?("::")
                  target_type_name = "#{self_type.stringify.split("::")[0...-1].join("::")}::#{target_type_name}"
                end
              %}
              when {{ target_type_name }}
                if cache && cache.active? "{{ method_name }}"
                  cache.hit("{{ method_name }}",
                    self.{{ foreign_key.id }}_column.to_sql_value, {{ target_type }}
                  ).first? || raise Lustra::SQL::RecordNotFoundError.new
                else
                  {{ target_type }}.query.where { raw({{ target_type }}.__pkey__) == self.{{ foreign_key.id }} }.first!
                end
            {% end %}
            else
              raise "Unknown polymorphic type '#{self.{{ type_key.id }}}' for " + {{ "#{self_type}##{method_name}" }} + "."
            end
        {% else %}
          {% if polymorphic_type %}
            if self.{{ fixed_type_key.id }} != {{ polymorphic_type }}
              {% if nilable %}
                return nil
              {% else %}
                raise Lustra::SQL::RecordNotFoundError.new
              {% end %}
            end
          {% end %}

          if cache && cache.active? "{{ method_name }}"
            {% if nilable %}
              @_cached_{{ method_name }} = cache.hit("{{ method_name }}",
                self.{{ foreign_key.id }}_column.to_sql_value, {{ relation_type }}
              ).first?
            {% else %}
              @_cached_{{ method_name }} = cache.hit("{{ method_name }}",
                self.{{ foreign_key.id }}_column.to_sql_value, {{ relation_type }}
              ).first? || raise Lustra::SQL::RecordNotFoundError.new
            {% end %}
          else
            {% if nilable %}
              qry = {{ relation_type }}.query.where { raw({{ relation_type }}.__pkey__) == self.{{ foreign_key.id }} }
              @_cached_{{ method_name }} = qry.first
            {% else %}
              qry = {{ relation_type }}.query.where { raw({{ relation_type }}.__pkey__) == self.{{ foreign_key.id }} }
              @_cached_{{ method_name }} = qry.first!
            {% end %}
          end
        {% end %}
      end
    end

    {% if nilable %}
      def {{ method_name }}! : {{ relation_type }}
        {{ method_name }}.not_nil!
      end

      def {{ method_name }}=(model : {{ relation_type_nilable }})
        if model
          if model.persisted?
            raise "#{model.__pkey_column__.name} must be defined when assigning a belongs_to relation." unless model.__pkey_column__.defined?

            @{{ foreign_key.id }}_column.value = model.__pkey__
            {% if polymorphic %}
              @{{ type_key.id }}_column.value = model.class.name
            {% elsif polymorphic_type %}
              @{{ fixed_type_key.id }}_column.value = {{ polymorphic_type }}
            {% end %}
          end

          @_cached_{{ method_name }} = model
          @_bt_pending_{{ method_name }} = !model.persisted?
        else
          @_cached_{{ method_name }} = nil
          @_bt_pending_{{ method_name }} = false
          @cache = nil
          @{{ foreign_key.id }}_column.value = nil
          {% if polymorphic %}
            @{{ type_key.id }}_column.value = nil
          {% elsif polymorphic_type %}
            @{{ fixed_type_key.id }}_column.value = nil
          {% end %}
        end
      end
    {% else %}
      def {{ method_name }}=(model : {{ relation_type }})
        if model.persisted?
          raise "#{model.__pkey_column__.name} must be defined when assigning a belongs_to relation." unless model.__pkey_column__.defined?

          @{{ foreign_key.id }}_column.value = model.__pkey__
          {% if polymorphic %}
            @{{ type_key.id }}_column.value = model.class.name
          {% elsif polymorphic_type %}
            @{{ fixed_type_key.id }}_column.value = {{ polymorphic_type }}
          {% end %}
        end

        @_cached_{{ method_name }} = model
        @_bt_pending_{{ method_name }} = !model.persisted?
      end
    {% end %}

    # :nodoc:
    # save the belongs_to model first if needed
    def _bt_save_{{ method_name }}
      _bt_check_cached_{{ method_name }}
      c = @_cached_{{ method_name }}

      return if c.nil?

      if c.persisted?
        @_bt_pending_{{ method_name }} = false
        @{{ foreign_key.id }}_column.value = c.__pkey__
        {% if polymorphic %}
          @{{ type_key.id }}_column.value = c.class.name
        {% elsif polymorphic_type %}
          @{{ fixed_type_key.id }}_column.value = {{ polymorphic_type }}
        {% end %}
      else
        if c.save
          @_bt_pending_{{ method_name }} = false
          @{{ foreign_key.id }}_column.value = c.__pkey__
          {% if polymorphic %}
            @{{ type_key.id }}_column.value = c.class.name
          {% elsif polymorphic_type %}
            @{{ fixed_type_key.id }}_column.value = {{ polymorphic_type }}
          {% end %}
        else
          add_error("{{ method_name }}", c.print_errors)
        end
      end
    end

    {% if touch %}
      # :nodoc:
      # touch the parent model's timestamp column
      def _bt_touch_{{ method_name }}
        parent = self.{{ method_name }}
        {% if nilable %}
          return if parent.nil?
        {% end %}

        {% if touch == true %}
          parent.touch
        {% else %}
          # Touch a specific column
          parent.{{ touch }} = Time.local
          parent.save!
        {% end %}

        # Reload the parent to ensure the timestamp is updated
        parent.reload
      end
    {% end %}

    {% if counter_cache %}
      # :nodoc:
      # Execute atomic counter cache update
      def _bt_increment_parent_counter_cache_{{ method_name }}(touch_parent = false)
        parent = self.{{ method_name }}
        {% if nilable %}
          return if parent.nil?
        {% end %}

        _bt_adjust_counter_{{ method_name }}(parent.class, parent.__pkey__, 1, touch_parent)
        parent.reload if touch_parent
      end

      private def update_with_counter_cache(columns)
        key = {{ foreign_key.id.stringify }}
        return previous_def unless columns.has_key?(key)

        # A partial or stale model may not know the current parent. Lock the
        # child until the write and both counter changes have finished.
        row =
          Lustra::SQL
            .select(Lustra::SQL.escape(key))
            .from(self.class.full_table_name)
            .where { var(self.class.__pkey__) == __pkey__ }
            .use_connection(self.class.connection)
            .with_lock
            .fetch_first

        return 0_i64 unless row

        old_id = row[key]
        new_id = self.{{ foreign_key.id }}

        affected = previous_def

        return affected if affected.zero? || old_id == new_id

        # Opposite moves must acquire parent locks in the same order.
        [{old_id, -1}, {new_id, 1}].sort_by! { |id, _| id.to_s }.each do |id, delta|
          _bt_adjust_counter_{{ method_name }}({{ relation_type }}, id, delta) unless id.nil?
        end

        affected
      end

      private def _bt_adjust_counter_{{ method_name }}(parent_class, parent_id, delta, touch_parent = false)
        {% if counter_cache == true %}
          counter_column_name = "#{self.class.table}_count"
        {% else %}
          counter_column_name = "{{ counter_cache.id }}"
        {% end %}

        escaped_column = Lustra::SQL.escape(counter_column_name)
        operator = delta < 0 ? "-" : "+"
        amount = delta.abs
        updates = {} of String => Lustra::SQL::WriteValue
        updates[counter_column_name] = Lustra::SQL.unsafe("#{escaped_column} #{operator} #{amount}")
        updates["updated_at"] = Time.local if touch_parent

        Lustra::SQL
          .update(parent_class.full_table_name)
          .set(updates)
          .where { var(parent_class.__pkey__) == parent_id }
          .execute(parent_class.connection)
      end
    {% end %}

    __on_init__ do
      {% if counter_cache %}
        {{ relation_type }}.register_counter_cache(
          {{ self_type }},
          {{ counter_cache == true ? nil : counter_cache.id.stringify }},
          {{ foreign_key.id.stringify }}
        )
      {% end %}

      # The inherited validation callback calls the subclass's association save method.
      {% parent = self_type.resolve.superclass %}
      {% unless parent < Lustra::Model && parent.constant(:RELATIONS).has_key?(method_name.id) %}
        {{ self_type }}.before(:validate) do |mdl|
          mdl.as(self)._bt_save_{{ method_name }}
        end
      {% end %}

      # Every model generates its effective associations. Skip ancestor callbacks
      # because a subclass can change or disable counter_cache and touch.
      {% if counter_cache || touch %}
        {{ self_type }}.after(:create) do |mdl|
          next unless mdl.class == self

          {% if counter_cache %}
            mdl.as(self)._bt_increment_parent_counter_cache_{{ method_name }}(
              touch_parent: {{ touch == true }}
            )
          {% end %}
          {% if touch && (!counter_cache || touch != true) %}
            mdl.as(self)._bt_touch_{{ method_name }}
          {% end %}
        end
      {% end %}

      {% if touch %}
        {{ self_type }}.after(:update) do |mdl|
          mdl.as(self)._bt_touch_{{ method_name }} if mdl.class == self
        end
      {% end %}
    end

    {% if polymorphic %}
      class Collection
        # Eager loading a polymorphic belongs_to relation runs one query for each
        # declared target type, then stores parents in the association cache.
        def with_{{ method_name }}(fetch_columns = false) : self
          before_eager_load do |query|
            collection = query.as(typeof(self))
            collection.cache.active "{{ method_name }}"

            {% for target_type in polymorphic_types %}
              sub_query = collection.polymorphic_key_subquery("{{ foreign_key.id }}", {{ type_key }}, {{ target_type }}.name)

              {{ target_type }}.query
                .where { raw("#{{{ target_type }}.table}.#{{{ target_type }}.__pkey__}").in?(sub_query) }
                .each(fetch_columns: fetch_columns) do |mdl|
                  collection.cache.set("{{ method_name }}", mdl.__pkey__, [mdl])
                end
            {% end %}
          end

          self
        end
      end
    {% else %}
      class Collection
        def with_{{ method_name }}(fetch_columns = false, &block : {{ relation_type }}::Collection ->) : self
          before_eager_load do |query|
            collection = query.as(typeof(self))
            {% if polymorphic_type %}
              sub_query = collection.polymorphic_key_subquery("{{ foreign_key.id }}", {{ fixed_type_key }}, {{ polymorphic_type }})
            {% else %}
              sub_query = collection.key_subquery("{{ foreign_key.id }}")
            {% end %}

            cached_qry = {{ relation_type }}.query.where { raw("#{{{ relation_type }}.table}.#{{{ relation_type }}.__pkey__}").in?(sub_query) }

            block.call(cached_qry)

            collection.cache.active "{{ method_name }}"

            cached_qry.each(fetch_columns: fetch_columns) do |mdl|
              collection.cache.set("{{ method_name }}", mdl.__pkey__, [mdl])
            end
          end

          self
        end

        def with_{{ method_name }}(fetch_columns = false) : self
          with_{{ method_name }}(fetch_columns) { }

          self
        end
      end
    {% end %}
  end
end
