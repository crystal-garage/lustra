# Writes the database schema and the applied migrations as SQL with `pg_dump`,
# and loads them into an empty database with `psql`.
module Lustra::Migration::Structure
  extend self

  # pg_dump writes a new random key on the restrict lines, and the version
  # comments differ between machines. Both would change the file on every dump.
  # PostgreSQL 16 and older reject `transaction_timeout`, and its default is 0.
  SKIPPED_LINE = /\A(\\(un)?restrict |-- Dumped (from database|by pg_dump) version |SET transaction_timeout = 0;)/

  # Returns the schema and the `__lustra_metadatas` rows of the connection,
  # without other data.
  def dump(connection : String = "default") : String
    env = pg_env(Lustra::SQL::ConnectionPool.uri(connection))
    schema = pg_dump(env, "--schema-only")
    # The first `migrate` creates the table. pg_dump fails on a missing table.
    return schema unless table?("__lustra_metadatas", connection)

    schema + pg_dump(env, "--data-only", "--inserts", "--table=__lustra_metadatas")
  end

  # Runs the SQL file in one transaction. Raises `Lustra::SQL::Error` if the
  # database has tables, because the file creates every table.
  def load(file : String, connection : String = "default") : Nil
    if user_tables(connection).exists?
      raise Lustra::SQL::Error.new("The database has tables. Load the file into an empty database.")
    end

    env = pg_env(Lustra::SQL::ConnectionPool.uri(connection))
    run("psql", env, "--no-psqlrc", "--quiet", "--single-transaction", "--set=ON_ERROR_STOP=1", "--file=#{file}")
  end

  private def user_tables(connection : String)
    Lustra::SQL.select("1")
      .from("pg_catalog.pg_tables")
      .where("schemaname NOT IN ('pg_catalog', 'information_schema')")
      .use_connection(connection)
  end

  private def table?(name : String, connection : String) : Bool
    user_tables(connection).where(tablename: name).exists?
  end

  # libpq rejects the URL parameters that only crystal-pg knows, such as
  # `max_pool_size`, so pg_dump gets the connection from the environment.
  # This also keeps the password out of the process list.
  private def pg_env(url : String) : Hash(String, String)
    info = PQ::ConnInfo.from_conninfo_string(url)
    env = {
      "PGHOST"     => info.host,
      "PGPORT"     => info.port.to_s,
      "PGDATABASE" => info.database,
      "PGUSER"     => info.user,
      "PGSSLMODE"  => info.sslmode.to_s.underscore.tr("_", "-"),
    }
    info.password.try { |password| env["PGPASSWORD"] = password }
    info.sslcert.try { |path| env["PGSSLCERT"] = path }
    info.sslkey.try { |path| env["PGSSLKEY"] = path }
    info.sslrootcert.try { |path| env["PGSSLROOTCERT"] = path }
    env
  end

  private def remove_skipped_lines(output : String) : String
    output.lines(chomp: false).reject(&.matches?(SKIPPED_LINE)).join
  end

  private def pg_dump(env : Hash(String, String), *options : String) : String
    remove_skipped_lines(run("pg_dump", env, *options, "--no-owner", "--no-privileges"))
  end

  private def run(command : String, env : Hash(String, String), *args : String) : String
    output = IO::Memory.new
    error = IO::Memory.new
    status = Process.run(command, args.to_a, env: env, output: output, error: error)
    raise Lustra::SQL::Error.new("#{command} failed: #{error.to_s.strip}") unless status.success?

    output.to_s
  rescue File::NotFoundError
    raise Lustra::SQL::Error.new("#{command} is not installed or not on PATH")
  end
end
