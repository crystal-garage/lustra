require "./node"

# A node managing the rendering of array in Postgres.
# - It renders `val IN (...)`.
# - If the array contains `nil`, it adds `OR val IS NULL`, because `IN` never matches NULL.
# - If the array passed as argument is empty, it renders `FALSE` instead.
class Lustra::Expression::Node::InArray < Lustra::Expression::Node
  def initialize(@target : Node, @array : Array(String)); end

  def resolve : String
    return "FALSE" if @array.empty?

    target = @target.resolve
    values = @array.reject("NULL")
    return "#{target} IS NULL" if values.empty?

    list = "#{target} IN (#{values.join(", ")})"
    values.size == @array.size ? list : "(#{list} OR #{target} IS NULL)"
  end
end
