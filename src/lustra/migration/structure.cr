# Writes the database schema and the applied migrations as SQL, with `pg_dump`.
module Lustra::Migration::Structure
  extend self

  # pg_dump writes a new random key on the restrict lines, and the version
  # comments differ between machines. Both would change the file on every dump.
  UNSTABLE_LINE = /\A(\\(un)?restrict |-- Dumped (from database|by pg_dump) version )/

  # Returns the schema and the `__lustra_metadatas` rows of the connection,
  # without other data.
  def dump(connection : String = "default") : String
    env = pg_env(Lustra::SQL::ConnectionPool.uri(connection))
    schema = pg_dump(env, "--schema-only")
    migrations = pg_dump(env, "--data-only", "--inserts", "--table=__lustra_metadatas")
    schema + migrations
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

  private def remove_unstable_lines(output : String) : String
    output.lines(chomp: false).reject(&.matches?(UNSTABLE_LINE)).join
  end

  private def pg_dump(env : Hash(String, String), *options : String) : String
    output = IO::Memory.new
    error = IO::Memory.new
    args = [*options, "--no-owner", "--no-privileges"]
    status = Process.run("pg_dump", args, env: env, output: output, error: error)
    raise Lustra::SQL::Error.new("pg_dump failed: #{error.to_s.strip}") unless status.success?

    remove_unstable_lines(output.to_s)
  rescue File::NotFoundError
    raise Lustra::SQL::Error.new("pg_dump is not installed or not on PATH")
  end
end
