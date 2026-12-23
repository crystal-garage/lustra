class Lustra::CLI::Database < Admiral::Command
  include Lustra::CLI::Command

  define_help description: "Manage the schema file of your database"

  class Dump < Admiral::Command
    include Lustra::CLI::Command

    define_help description: "Write the schema and the applied migrations, without other data, to a SQL file"
    define_flag file : String,
      default: "src/db/structure.sql",
      short: f,
      description: "The file to write"

    def run_impl
      structure = Lustra::Migration::Structure.dump
      Dir.mkdir_p(File.dirname(flags.file))
      File.write(flags.file, structure)
      puts "Wrote #{flags.file}"
    end
  end

  class Load < Admiral::Command
    include Lustra::CLI::Command

    define_help description: "Load the schema and the applied migrations into an empty database"
    define_flag file : String,
      default: "src/db/structure.sql",
      short: f,
      description: "The file to load"

    def run_impl
      Lustra::Migration::Structure.load(flags.file)
      puts "Loaded #{flags.file}"
    end
  end

  register_sub_command dump, type: Dump
  register_sub_command load, type: Load

  def run_impl
    puts help
  end
end
