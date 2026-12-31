class Lustra::Migration::FullTextSearchableOperation < Lustra::Migration::Operation
  module Priority
    VERY_IMPORTANT = 'A'
    IMPORTANT      = 'B'
    NORMAL         = 'C'
    LOW            = 'D'
  end

  getter table : String
  getter trigger_name : String
  getter function_name : String
  getter catalog : String
  getter dest_field : String

  getter src_fields : Array({String, Char})

  def initialize(
    @table,
    @src_fields,
    @catalog = "pg_catalog.english",
    trigger_name = nil,
    function_name = nil,
    @dest_field = "full_text_vector",
  )
    raise "Source fields cannot be empty" if @src_fields.empty?

    @table = table

    @trigger_name = trigger_name || "tsv_update_#{table}"
    @function_name = function_name || "tsv_trigger_#{table}"
  end

  private def ensure_priority!(field_priority : Char)
    unless field_priority >= 'A' && field_priority <= 'D'
      raise "Priority level for tsvector range from 'A' (higher) to 'D' (lower)"
    end
  end

  private def print_concat_rules(use_new = true)
    src_fields.join(" || ") do |(field_name, field_priority)|
      ensure_priority!(field_priority)

      "setweight(to_tsvector(#{Lustra::Expression[catalog]}, coalesce(#{use_new && "new." || ""}#{quote_column(field_name)}, ''))," +
        " #{Lustra::Expression[field_priority]})"
    end
  end

  private def print_trigger : Array(String)
    op = "new.#{quote_column(dest_field)} := #{print_concat_rules};"

    cr_fn = <<-SQL
      CREATE OR REPLACE FUNCTION #{function_name}() RETURNS trigger AS $$
      begin
        #{op}
        return new;
      end
      $$ LANGUAGE plpgsql;
      SQL

    cr_tr = <<-SQL
      CREATE TRIGGER #{trigger_name} BEFORE INSERT OR UPDATE
         ON #{table} FOR EACH ROW EXECUTE PROCEDURE #{function_name}();
      SQL

    [cr_fn, cr_tr]
  end

  private def print_update_current_data
    op = print_concat_rules(use_new: false)

    [
      Lustra::SQL
        .update(table)
        .set({"#{dest_field}" => Lustra::Expression.unsafe(op)})
        .to_sql,
    ]
  end

  private def print_delete_trigger
    [
      "DROP TRIGGER #{trigger_name} ON #{table}",
      "DROP FUNCTION #{function_name}()",
    ]
  end

  def up : Array(String)
    print_trigger + print_update_current_data
  end

  def down : Array(String)
    print_delete_trigger
  end
end

module Lustra::Migration::FullTextSearchableHelpers
  # Add a `tsvector` field to a table.
  # Create column, index and trigger.
  def add_full_text_searchable(
    table,
    on : Array(Tuple(String, Char)),
    column_name = "full_text_vector",
    catalog = "pg_catalog.english",
    trigger_name = nil,
    function_name = nil,
  )
    # Existing rows are filled after the column is added.
    add_column(table, column_name, "tsvector", nullable: true)
    create_index(table, column_name, using: "gin")
    add_operation(
      Lustra::Migration::FullTextSearchableOperation.new(
        table,
        on,
        catalog,
        trigger_name,
        function_name,
        column_name
      )
    )
  end
end

module Lustra::Migration::FullTextSearchableTableHelpers
  def full_text_searchable(
    on : Array(Tuple(String, Char)),
    column_name = "full_text_vector",
    catalog = "pg_catalog.english",
    trigger_name = nil,
    function_name = nil,
  )
    column(column_name, "tsvector", index: "gin")

    migration.try(&.add_operation(
      Lustra::Migration::FullTextSearchableOperation.new(
        full_name,
        on,
        catalog,
        trigger_name || "tsv_update_#{name}",
        function_name || "tsv_trigger_#{name}",
        column_name
      )
    ))
  end

  def full_text_searchable(
    on : String,
    column_name = "full_text_vector",
    catalog = "pg_catalog.english",
    trigger_name = nil,
    function_name = nil,
  )
    full_text_searchable([{on, 'C'}], column_name, catalog, trigger_name, function_name)
  end

  def full_text_searchable(
    on : Array(String),
    column_name = "full_text_vector",
    catalog = "pg_catalog.english",
    trigger_name = nil,
    function_name = nil,
  )
    raise "cannot implement tsv_searchable because empty array was given" if on.empty?

    fields = on.map { |name| {name, 'C'} }

    full_text_searchable(fields, column_name, catalog, trigger_name, function_name)
  end
end
