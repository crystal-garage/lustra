require "./query/**"

module Lustra::SQL::SelectBuilder
  include Query::Select
  include Query::From
  include Query::Join

  include Query::Where
  include Query::Having

  include Query::OrderBy
  include Query::GroupBy
  include Query::OffsetLimit
  include Query::Aggregate

  include Query::CTE
  include Query::Window
  include Query::Lock

  include Query::Execute
  include Query::Fetch
  include Query::Pluck

  include Query::Connection
  include Query::Change
  include Query::BeforeQuery
  include Query::WithPagination

  def initialize(
    @distinct_value = nil,
    @cte = {} of String => Lustra::SQL::SelectBuilder | String,
    @columns = [] of SQL::Column,
    @froms = [] of SQL::From,
    @joins = [] of SQL::Join,
    @wheres = [] of Lustra::Expression::Node,
    @havings = [] of Lustra::Expression::Node,
    @windows = [] of {String, String},
    @group_bys = [] of Symbolic,
    @order_bys = [] of Lustra::SQL::Query::OrderBy::Record,
    @limit = nil,
    @offset = nil,
    @lock = nil,
    @before_query_triggers = [] of Lustra::SQL::SelectBuilder -> Nil,
  )
  end

  # Duplicate the query
  def dup : self
    copy = self.class.new(
      distinct_value: @distinct_value,
      cte: @cte.dup,
      columns: @columns.dup,
      froms: @froms.dup,
      joins: @joins.dup,
      wheres: @wheres.dup,
      havings: @havings.dup,
      windows: @windows.dup,
      group_bys: @group_bys.dup,
      order_bys: @order_bys.dup,
      limit: @limit,
      offset: @offset,
      lock: @lock,
      before_query_triggers: @before_query_triggers.dup
    )
    copy.default_wildcard_table = @default_wildcard_table
    copy.use_connection(connection_name)
  end

  def to_sql : String
    [
      print_ctes,
      print_select,
      print_froms,
      print_joins,
      print_wheres,
      print_group_bys,
      print_havings,
      print_windows,
      print_order_bys,
      print_limit_offsets,
      print_lock,
    ].compact.reject(&.empty?).join(" ")
  end

  # Convert a single-table selection to a delete. Reject unsupported scopes
  # instead of silently widening the write to more rows.
  def to_delete
    table, predicates = write_scope
    DeleteQuery.new(table, predicates).use_connection(connection_name)
  end

  # Convert a selection to an update using the same restrictions as `to_delete`.
  def to_update
    table, predicates = write_scope
    UpdateQuery.new(table, predicates).use_connection(connection_name)
  end

  private def write_scope
    unless @froms.size == 1 && @froms.first.var.nil?
      raise QueryBuildingError.new("Bulk writes require one unaliased table")
    end

    table = @froms.first.value
    if table.is_a?(SelectBuilder)
      raise QueryBuildingError.new("Cannot write to a subquery")
    end

    validate_write_scope!

    predicates =
      if @limit || @offset || !@joins.empty?
        scoped_write_predicates(table)
      else
        @wheres.dup
      end

    {table, predicates}
  end

  private def validate_write_scope!
    if @distinct_value || !@group_bys.empty? || !@havings.empty? || !@cte.empty? || !@windows.empty? || @lock
      raise QueryBuildingError.new("Cannot preserve DISTINCT, GROUP BY, HAVING, WITH, WINDOW or locking clauses in a bulk write")
    end
  end

  protected def scoped_write_predicates(table)
    raise QueryBuildingError.new("Bulk writes with LIMIT, OFFSET or JOIN require a model with a primary key")
  end
end
