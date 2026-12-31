require "./operation"

module Lustra::Migration
  # :nodoc:
  # The operations of one `dir.down { }` block. The block describes the rollback
  # itself, so they run as written: in order and not reversed.
  class DownBlock < Operation
    getter operations = [] of Operation

    def up : Array(String)
      [] of String
    end

    def down : Array(String)
      @operations.flat_map(&.up)
    end
  end
end
