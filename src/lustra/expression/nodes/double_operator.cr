require "./node"

# A node managing the rendering of
# combination operations like `<val1> <op> <val2>`
class Lustra::Expression::Node::DoubleOperator < Lustra::Expression::Node
  def initialize(@a : Node, @b : Node, @op : String); end

  def resolve : String
    if @op.in?("AND", "OR")
      "(#{@a.resolve_condition} #{@op} #{@b.resolve_condition})"
    else
      "(#{@a.resolve} #{@op} #{@b.resolve})"
    end
  end
end
