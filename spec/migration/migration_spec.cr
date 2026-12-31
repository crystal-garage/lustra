require "../spec_helper"
require "./12345_migration_by_file"

module MigrationSpec
  extend self

  class TestManager < Lustra::Migration::Manager
    def initialize
      super
    end
  end

  class RecordingMigration < MigrationByFile
    getter uid : Int64

    def initialize(@uid : Int64, @steps : Array(String))
    end

    def change(dir)
      @steps << "#{dir.up? ? "up" : "down"} #{uid}"
    end
  end

  class ConcurrentIndexMigration < MigrationByFile
    disable_ddl_transaction!

    def uid : Int64
      5312361_i64
    end

    def change(dir)
      dir.up { execute("CREATE INDEX CONCURRENTLY concurrent_index ON concurrent_items (name)") }
      dir.down { execute("DROP INDEX CONCURRENTLY concurrent_index") }
    end
  end

  class Migration1
    include Lustra::Migration

    def change(dir)
      create_table(:test) do |t|
        t.column :first_name, "string", index: true
        t.column :last_name, "string", unique: true

        t.column :tags, "string", array: true, index: "gin"

        t.index "lower(first_name || ' ' || last_name)", using: :btree

        t.timestamps
      end
    end
  end

  class Migration2
    include Lustra::Migration

    def change(dir)
      add_column "test", "middle_name", "text"
      create_index "test", "middle_name DESC"
    end
  end

  class PlainExecuteMigration5312357
    include Lustra::Migration

    def change(dir)
      create_table("plain_logs") { |t| t.column "name", "string" }
      execute("INSERT INTO plain_logs (name) VALUES ('up')")
    end
  end

  class DirectedExecuteMigration5312358
    include Lustra::Migration

    def change(dir)
      dir.up do
        execute("CREATE TABLE directed_logs (name text)")
        execute("INSERT INTO directed_logs VALUES ('up')")
      end
      dir.down { execute("INSERT INTO directed_logs VALUES ('down')") }
    end
  end

  class DownBlockMigration5312360
    include Lustra::Migration

    def change(dir)
      dir.up { execute("CREATE TABLE down_logs (name text)") }

      dir.down do
        add_column "down_logs", "note", "text", nullable: true
        execute("INSERT INTO down_logs VALUES ('first', 'a')")
        execute("INSERT INTO down_logs VALUES ('second', 'b')")
      end

      # A rollback starts from the end, so this column is dropped before the block runs.
      add_column "down_logs", "extra", "text", nullable: true
    end
  end

  class ColumnNamesMigration5312363
    include Lustra::Migration

    def change(dir)
      create_table("column_names") do |t|
        t.column "order", "int", index: true
        t.column "\"group\"", "int"
        t.column "userId", "string", unique: true
        t.references to: "column_names", name: "user", null: true
        t.index ["order", "lower(\"userId\")"]
        t.full_text_searchable on: "userId"
      end

      add_column "column_names", "limit", "int", nullable: true, comment: "Quoted"
      change_column_type "column_names", "limit", "int", "bigint"
      change_column_null "column_names", "limit", false, "0"
      change_column_default "column_names", "limit", {from: nil, to: "0"}
      change_column_comment "column_names", "limit", {from: "Quoted", to: nil}
      rename_column "column_names", "limit", "offset"
      drop_column "column_names", "group", "int"
    end
  end

  class ConstraintMigration5312359
    include Lustra::Migration

    def change(dir)
      dir.up { execute("CREATE TABLE scores (value int[])") }
      add_containment_check("scores", "value", "{1,2,3}")
    end
  end

  temporary do
    describe "Migration" do
      it "discover UID from class name" do
        Migration1.new.uid.should eq 1
      end

      it "discover UID from file name" do
        MigrationByFile.new.uid.should eq 12_345
      end

      it "apply migration" do
        temporary do
          Lustra::Migration::Manager.instance.reinit!
          Migration1.new.apply

          Lustra::Reflection::Table.public.where { table_name == "test" }.empty?.should be_false

          table = Lustra::Reflection::Table.public.find_by! { table_name == "test" }
          columns = table.columns

          columns.dup.where { column_name == "first_name" }.empty?.should be_false
          columns.dup.where { column_name == "last_name" }.empty?.should be_false

          table.indexes.size.should eq 6

          Migration2.new.apply
          columns = table.columns
          columns.dup.where { column_name == "middle_name" }.empty?.should be_false
          table.indexes.size.should eq 7

          # Revert the last migration
          Migration2.new.apply(Lustra::Migration::Direction::Down)
          columns = table.columns
          columns.dup.where { column_name == "middle_name" }.empty?.should be_true
          table.indexes.size.should eq 6

          # Revert the table migration
          Migration1.new.apply(Lustra::Migration::Direction::Down)
          Lustra::Reflection::Table.public.where { table_name == "test" }.empty?.should be_true
        end
      end
    end
  end

  describe "Migration#execute" do
    it "does not roll back when the direction is not given" do
      temporary do
        reinit_migration_manager
        PlainExecuteMigration5312357.new.apply

        expect_raises(Lustra::Migration::IrreversibleMigration, /PlainExecuteMigration5312357/) do
          PlainExecuteMigration5312357.new.apply(Lustra::Migration::Direction::Down)
        end
        Lustra::SQL.select.from("plain_logs").count.should eq(1)
      end
    end

    it "runs only the statements of the direction" do
      temporary do
        reinit_migration_manager
        DirectedExecuteMigration5312358.new.apply
        DirectedExecuteMigration5312358.new.apply(Lustra::Migration::Direction::Down)

        Lustra::SQL.select.from("directed_logs").pluck_col("name").should eq(["up", "down"])
      end
    end
  end

  describe "Migration::Direction#down" do
    it "runs the block as written" do
      temporary do
        reinit_migration_manager
        DownBlockMigration5312360.new.apply
        DownBlockMigration5312360.new.apply(Lustra::Migration::Direction::Down)

        Lustra::SQL.select.from("down_logs").to_a.should eq([
          {"name" => "first", "note" => "a"},
          {"name" => "second", "note" => "b"},
        ])
      end
    end
  end

  describe "Migration column names" do
    it "accepts reserved words and capital letters" do
      temporary do
        reinit_migration_manager
        ColumnNamesMigration5312363.new.apply

        Lustra::SQL.insert("column_names", {order: 1, userId: "a"}).execute
        Lustra::SQL.select.from("column_names").fetch_first!.keys
          .should eq(["id", "order", "userId", "user", "full_text_vector", "offset"])

        ColumnNamesMigration5312363.new.apply(Lustra::Migration::Direction::Down)
        Lustra::SQL.select.from("pg_tables").where(tablename: "column_names").count.should eq(0)
      end
    end
  end

  describe "Migration#add_containment_check" do
    it "drops the constraint on rollback" do
      temporary do
        reinit_migration_manager
        ConstraintMigration5312359.new.apply
        constraints = Lustra::SQL.select.from("pg_constraint").where(conname: "scores_value_bounds_check")
        constraints.count.should eq(1)

        ConstraintMigration5312359.new.apply(Lustra::Migration::Direction::Down)
        constraints.count.should eq(0)
      end
    end
  end

  describe "Migration#disable_ddl_transaction!" do
    it "applies and rolls back outside a transaction, also when there are views" do
      steps = [] of String
      manager = TestManager.new
      manager.add(ConcurrentIndexMigration.new)
      manager.add(RecordingMigration.new(5312362_i64, steps))
      Lustra::SQL.execute("CREATE TABLE concurrent_items (name text)")
      Lustra::View.register(:concurrent_view) { |view| view.query "SELECT name FROM concurrent_items" }
      indexes = Lustra::SQL.select.from("pg_indexes").where(indexname: "concurrent_index")

      manager.apply_all
      indexes.count.should eq(1)
      steps.should eq(["up 5312362"])
      Lustra::SQL.select.from("concurrent_view").count.should eq(0)

      manager.apply_to(-2)
      indexes.count.should eq(0)
      manager.migrations_up.should be_empty
    ensure
      Lustra::View.clear
      Lustra::SQL.execute("DROP TABLE concurrent_items CASCADE")
      Lustra::SQL.delete("__lustra_metadatas").where { value.in?(["5312361", "5312362"]) }.execute
    end
  end

  describe "Migration::Manager lock" do
    it "raises while another process runs migrations" do
      steps = [] of String
      manager = TestManager.new
      manager.add(RecordingMigration.new(1_i64, steps))

      DB.open(Lustra::SQL::ConnectionPool.uri("default")) do |other|
        other.using_connection do |connection|
          connection.scalar("SELECT pg_advisory_lock(#{Lustra::Migration::Manager::LOCK_KEY})")

          expect_raises(Lustra::Migration::ConcurrentMigrationError) { manager.apply_all }
          expect_raises(Lustra::Migration::ConcurrentMigrationError) { manager.up(1_i64) }
          expect_raises(Lustra::Migration::ConcurrentMigrationError) { manager.down(1_i64) }
          expect_raises(Lustra::Migration::ConcurrentMigrationError) { manager.apply_to(1) }
          steps.should be_empty

          connection.scalar("SELECT pg_advisory_unlock(#{Lustra::Migration::Manager::LOCK_KEY})")
          manager.up(1_i64)
          manager.down(1_i64)
          connection.scalar("SELECT pg_try_advisory_lock(#{Lustra::Migration::Manager::LOCK_KEY})").should be_true
        end
      end
    end

    it "skips the migrations that another process applied" do
      temporary do
        steps = [] of String
        managers = Array.new(2) do
          TestManager.new.tap do |manager|
            manager.add(RecordingMigration.new(1_i64, steps))
            manager.ensure_ready
          end
        end

        managers.each(&.apply_all)
        steps.should eq(["up 1"])
      end
    end
  end

  describe "Migration::Manager#apply_to" do
    it "applies missing migrations in ascending order before reverting newer ones in descending order" do
      temporary do
        manager = TestManager.new
        steps = [] of String
        [4_i64, 1_i64, 3_i64, 2_i64].each { |uid| manager.add(RecordingMigration.new(uid, steps)) }
        manager.up(3_i64)
        manager.up(4_i64)
        steps.clear

        manager.apply_to(2)

        steps.should eq(["up 1", "up 2", "down 4", "down 3"])
        manager.refresh
        manager.migrations_up.should eq(Set{1_i64, 2_i64})
      end
    end

    it "limits mixed migrations to the requested direction" do
      temporary do
        manager = TestManager.new
        manager.add(Migration1.new)
        manager.add(Migration2.new)
        manager.add(MigrationByFile.new)
        manager.up(12_345_i64)

        manager.apply_to(1, direction: :up)
        manager.migrations_up.should eq(Set{1_i64, 12_345_i64})

        manager.apply_to(2, direction: :down)
        manager.refresh
        manager.migrations_up.should eq(Set{1_i64})
      end
    end

    it "rejects a negative version when no migrations are applied" do
      temporary do
        manager = Lustra::Migration::Manager.instance.reinit!
        expect_raises(Exception, Lustra::ErrorMessages.no_migration_yet(-1)) { manager.apply_to(-1) }
      end
    end

    it "counts negative versions from applied migrations even when newer migrations are pending" do
      temporary do
        manager = Lustra::Migration::Manager.instance.reinit!
        manager.up(1_i64)
        manager.up(2_i64)

        manager.apply_to(-1)
        manager.refresh
        manager.migrations_up.to_a.should eq([1_i64])

        manager.apply_to(-2, direction: :down)
        manager.refresh
        manager.migrations_up.should be_empty
      end
    end

    it "skips gaps in the applied migration IDs when resolving a negative version" do
      temporary do
        manager = Lustra::Migration::Manager.instance.reinit!
        manager.up(1_i64)
        manager.up(12_345_i64)

        manager.apply_to(-1_i64)
        manager.refresh
        manager.migrations_up.to_a.should eq([1_i64])
      end
    end
  end

  describe Lustra::CLI::Migration::Rollback do
    it "does nothing when no migrations are applied" do
      temporary do
        manager = Lustra::Migration::Manager.instance.reinit!
        Lustra::CLI::Migration::Rollback.new([] of String).run_impl
        manager.migrations_up.should be_empty
      end
    end

    it "rolls back one migration by default, including the last remaining one" do
      temporary do
        manager = Lustra::Migration::Manager.instance.reinit!
        manager.up(1_i64)
        manager.up(2_i64)

        Lustra::CLI::Migration::Rollback.new([] of String).run_impl
        manager.migrations_up.to_a.should eq([1_i64])

        Lustra::CLI::Migration::Rollback.new([] of String).run_impl
        manager.refresh
        manager.migrations_up.should be_empty
      end
    end

    it "rolls back only the requested number of applied migrations" do
      temporary do
        manager = Lustra::Migration::Manager.instance.reinit!
        manager.up(1_i64)
        manager.up(2_i64)
        manager.up(12_345_i64)

        Lustra::CLI::Migration::Rollback.new(["0"]).run_impl
        manager.migrations_up.size.should eq(3)

        Lustra::CLI::Migration::Rollback.new(["2"]).run_impl
        manager.refresh
        manager.migrations_up.to_a.should eq([1_i64])
      end
    end

    it "rolls back all applied migrations when the count equals or exceeds their number" do
      ["2", "3"].each do |count|
        temporary do
          manager = Lustra::Migration::Manager.instance.reinit!
          manager.up(1_i64)
          manager.up(2_i64)

          Lustra::CLI::Migration::Rollback.new([count]).run_impl
          manager.refresh
          manager.migrations_up.should be_empty
        end
      end
    end
  end

  describe "Migration" do
    it "reports each duplicate migration UID once and excludes unique UIDs" do
      temporary do
        manager = TestManager.new
        3.times { manager.add(Migration1.new) }
        2.times { manager.add(Migration2.new) }
        manager.add(MigrationByFile.new)

        expect_raises(Exception, Lustra::ErrorMessages.migration_not_unique([1_i64, 2_i64])) do
          manager.ensure_ready
        end
      end
    end

    it "checks for duplicate UIDs when a migration is added after initialization" do
      temporary do
        manager = TestManager.new
        manager.add(Migration1.new)
        manager.ensure_ready
        manager.add(Migration1.new)

        expect_raises(Exception, Lustra::ErrorMessages.migration_not_unique([1_i64])) do
          manager.ensure_ready
        end
      end
    end

    it "keeps existing views on both connections when a migration fails" do
      manager = TestManager.new
      manager.add(Migration2.new) # The table from Migration1 is missing.
      Lustra::SQL.execute("CREATE VIEW migration_original AS SELECT 1 AS value")
      Lustra::SQL.execute("secondary", "CREATE VIEW migration_secondary AS SELECT 2 AS value")
      Lustra::View.register(:migration_original) { |view| view.query "SELECT 3 AS value" }
      Lustra::View.register(:migration_secondary) do |view|
        view.connection "secondary"
        view.query "SELECT 4 AS value"
      end

      error = expect_raises(Lustra::SQL::Error) { manager.apply_all }
      error.cause.as(PQ::PQError).field_message(:code).should eq("42P01") # undefined_table

      Lustra::SQL.select("value").from("migration_original").scalar(Int32).should eq(1)
      Lustra::SQL.select("value").from("migration_secondary").use_connection("secondary").scalar(Int32).should eq(2)
    ensure
      Lustra::View.clear
      Lustra::SQL.execute("DROP VIEW IF EXISTS migration_original")
      Lustra::SQL.execute("secondary", "DROP VIEW IF EXISTS migration_secondary")
    end

    it "restores the original view and migration state if recreation fails inside a transaction" do
      manager = TestManager.new
      manager.add(Migration1.new)
      temporary do
        Lustra::SQL.execute("CREATE VIEW migration_original AS SELECT 1 AS value")
        Lustra::View.register(:migration_original) { |view| view.query "SELECT * FROM missing_source" }

        expect_raises(Lustra::SQL::Error, /missing_source/) { manager.apply_all }

        manager.migrations_up.should be_empty
        manager.refresh
        manager.migrations_up.should be_empty
        Lustra::SQL.select("value").from("migration_original").scalar(Int32).should eq(1)

        Lustra::View.register(:migration_original) { |view| view.query "SELECT 2 AS value" }
        manager.apply_all
        manager.migrations_up.to_a.should eq([1_i64])
        Lustra::SQL.select("value").from("migration_original").scalar(Int32).should eq(2)
      end
      manager.migrations_up.should be_empty
    ensure
      Lustra::View.clear
    end

    it "keeps the views when no migration is pending" do
      temporary do
        manager = TestManager.new
        manager.add(Migration1.new)
        Lustra::View.register(:migration_times) do |view|
          view.materialized true
          view.query "SELECT clock_timestamp()::text AS time"
        end
        time = -> { Lustra::SQL.select("time").from("migration_times").scalar(String) }

        manager.apply_all
        first = time.call
        manager.apply_all
        time.call.should eq(first)

        manager.add(RecordingMigration.new(5312364_i64, [] of String))
        manager.apply_all
        time.call.should_not eq(first)
      end
    ensure
      Lustra::View.clear
    end

    it "run migrations apply_all multiple times" do
      temporary do
        Lustra::Migration::Manager.instance.reinit!
        # Ensure that multiple migration apply_all's can run without issue
        2.times { Lustra::Migration::Manager.instance.apply_all }
      end
    end
  end
end
