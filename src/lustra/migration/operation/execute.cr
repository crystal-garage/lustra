require "./operation"

module Lustra::Migration
  class Execute < Operation
    # Without `down_sql`, the operation cannot be rolled back.
    def initialize(@sql : String, @down_sql : String? = nil)
    end

    def up : Array(String)
      [@sql]
    end

    def down : Array(String)
      [@down_sql || irreversible!]
    end
  end
end
