require "./migration"

# The migration manager is a singleton, it load all the migrations,
# check which one are `up` and `down`, and can trigger one or multiple
# downgrade / upgrade of the database.
#
# The migration system needs the creation of a table named `__lustra_metadatas`
# in your database. This table will be created automatically on the first
# initialization of the Migration Manager.
#
class Lustra::Migration::Manager
  include Lustra::ErrorMessages

  # Used to migrate between metadata version, in case we need it in the future.
  METADATA_VERSION = "1"

  # :nodoc:
  # The key of the PostgreSQL advisory lock. PostgreSQL keeps these locks per database.
  LOCK_KEY = 7_815_128_326_459_425_377_i64

  # To access to the manager
  #
  # ```
  # Lustra::Migration::Manager.instance
  # ```
  def self.instance
    @@instance ||= Manager.new
  end

  # Return the list of all the migrations loaded into the system.
  @migrations : Array(Lustra::Migration) = [] of Lustra::Migration
  @loaded : Bool = false

  # Return a set of uid of the current up migrations.
  @migrations_up : Set(Int64) = Set(Int64).new

  def migrations_up
    ensure_ready
    @migrations_up
  end

  protected def initialize
  end

  # :nodoc:
  def add(x : Lustra::Migration)
    @loaded = false
    @migrations << x
  end

  def current_version
    ensure_ready

    return if @migrations_up.empty?

    @migrations_up.max
  end

  def max_version : Int64?
    if @migrations.size > 0
      @migrations.max_of(&.uid)
    end
  end

  private def rollback_target(version)
    raise no_migration_yet(version) if @migrations_up.empty?

    remaining = @migrations_up.size + version
    remaining > 0 ? @migrations_up.to_a.sort![remaining - 1] : 0_i64
  end

  # A negative version rolls back that many applied migrations without
  # filling gaps in the migration history.
  def apply_to(version, direction = :both)
    with_lock { apply_to_version(version, direction) }
  end

  private def apply_to_version(version, direction)
    target = version < 0 ? rollback_target(version) : version
    upgrades, downgrades = @migrations.map(&.uid).partition { |uid| uid <= target }
    upgrades.reject! { |uid| @migrations_up.includes?(uid) }
    downgrades.select! { |uid| @migrations_up.includes?(uid) }

    operations = [] of {Int64, Migration::Direction}
    if version >= 0 && (direction == :both || direction == :up)
      upgrades.sort!.each { |uid| operations << {uid, Migration::Direction::Up} }
    end
    if direction == :both || direction == :down
      downgrades.sort!.reverse_each { |uid| operations << {uid, Migration::Direction::Down} }
    end

    if operations.empty?
      Log.info { "Nothing to do." }
      return
    end

    Log.info { "Migrations will be applied (in this order):" }
    operations.each do |(uid, d)|
      Log.info { "#{d.up? ? "[ UP ]" : "[DOWN]"} #{uid} - #{find(uid).class.name}" }
    end

    operations.each do |(uid, d)|
      d.up? ? up(uid) : down(uid)
    end
  end

  # Apply all the migrations not yet applied.
  def apply_all
    with_lock do
      pending = @migrations.reject { |migration| commited?(migration) }.sort_by!(&.uid)
      # A changed view needs a migration to take effect.
      next Log.info { "Nothing to do." } if pending.empty?

      connections = Lustra::View.migration_connections

      if connections.empty?
        apply_batch(pending)
      else
        # The views are replaced in a transaction, so a migration that cannot
        # run in one gets its own batch and leaves the views in place.
        batches = pending.chunks(&.disable_ddl_transaction?)
        batches << {false, [] of Lustra::Migration} if batches.last[0]
        batches.each do |outside_transaction, batch|
          outside_transaction ? apply_batch(batch) : apply_with_views(connections.dup, batch)
        end
      end
    end
  end

  # Only one process can run migrations on a database at a time.
  private def with_lock(&) : Nil
    Lustra::SQL::ConnectionPool.with_connection("default") do |cnx|
      # PostgreSQL releases a transaction lock itself, also after an error.
      in_transaction = cnx._in_transaction?
      function = in_transaction ? "pg_try_advisory_xact_lock" : "pg_try_advisory_lock"

      unless Lustra::SQL.select("#{function}(#{LOCK_KEY})").scalar(Bool)
        raise ConcurrentMigrationError.new("Cannot run migrations because another process is running migrations.")
      end

      begin
        # Another process can apply migrations before this one gets the lock.
        @loaded ? refresh : ensure_ready
        yield
      ensure
        Lustra::SQL.execute("SELECT pg_advisory_unlock(#{LOCK_KEY})") unless in_transaction || cnx.closed?
      end
    end
  end

  # Commit the migration connection first so a failed migration commit
  # still rolls back the named connections' view changes.
  private def apply_with_views(connections : Array(String), batch : Array(Lustra::Migration)) : Nil
    if connection = connections.pop?
      completed = false
      Lustra::SQL.with_savepoint(connection_name: connection) do
        apply_with_views(connections, batch)
        completed = true
      end
      # An explicit rollback must also abort the other connections.
      raise Lustra::SQL::Error.new("Migration batch rolled back") unless completed
      return
    end

    Lustra::SQL::ConnectionPool.with_connection("default") do |cnx|
      previous = @migrations_up.dup
      cnx._save_rollbacks << -> {
        @migrations_up.clear.concat(previous)
        nil
      }
    end

    Lustra::View.apply(:drop)
    apply_batch(batch)
    Lustra::View.apply(:create)
  end

  private def apply_batch(batch : Array(Lustra::Migration)) : Nil
    batch.each do |migration|
      migration.apply
      @migrations_up.add(migration.uid)
    end
  end

  # Return `true` if the migration has been committed (already applied to the database).
  # or `false` otherwise
  def commited?(m : Lustra::Migration)
    @migrations_up.includes?(m.uid)
  end

  # Create if needed the metadata table
  # to save the migrations.
  def ensure_ready
    unless @loaded
      ensure_unicity!

      Lustra::SQL.execute <<-SQL
        CREATE TABLE IF NOT EXISTS __lustra_metadatas ( metatype text NOT NULL, value text NOT NULL );
        SQL

      Lustra::SQL.execute <<-SQL
        CREATE UNIQUE INDEX IF NOT EXISTS __lustra_metadatas_idx ON __lustra_metadatas (metatype, value);
        SQL

      load_existing_migrations

      @loaded = true
    end
  end

  # Force reloading the migration system
  # Recheck all the current up migrations
  # and the metadata table.
  # This is useful if you access to the migration process
  # through another program, or during specs
  def reinit!
    @loaded = false
    ensure_ready
    self
  end

  # :nodoc:
  private def ensure_unicity!
    duplicates = @migrations.tally_by(&.uid).select { |_, count| count > 1 }.keys
    raise migration_not_unique(duplicates) unless duplicates.empty?
  end

  # Fetch all the migrations already activated on the database.
  def load_existing_migrations
    @migrations_up.clear

    Lustra::SQL.select("*")
      .from("__lustra_metadatas")
      .where(metatype: "migration").map { |m| @migrations_up.add(Int64.new(m["value"].as(String))) }
  end

  def refresh
    load_existing_migrations
  end

  # Fetch the migration instance with the selected number
  def find(number)
    number = Int64.new(number)
    @migrations.find(&.uid.==(number)) || raise migration_not_found(number)
  end

  # Force up a migration; throw error if the migration is already up
  def up(number : Int64) : Nil
    m = find(number)

    with_lock do
      raise migration_already_up(number) if migrations_up.includes?(number)

      m.apply
      @migrations_up.add(m.uid)
    end
  end

  # Force down a migration; throw error if the mgiration is already down
  def down(number : Int64) : Nil
    m = find(number)

    with_lock do
      raise migration_already_down(number) unless migrations_up.includes?(number)

      m.apply(Lustra::Migration::Direction::Down)
      @migrations_up.delete(m.uid)
    end
  end

  # Print out the status ( up | down ) of all migrations found by the manager.
  def print_status : String
    ensure_ready

    @migrations.sort do |a, b|
      a.as(Lustra::Migration).uid <=> b.as(Lustra::Migration).uid
    end.join("\n") do |m|
      active = @migrations_up.includes?(m.uid)
      "[#{active ? "✓".colorize.green : "✗".colorize.red}] #{m.uid} - #{m.class.name}"
    end
  end
end
