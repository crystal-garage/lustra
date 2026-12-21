require "../spec_helper"
require "./12345_migration_by_file"

module MigrationSpec
  extend self

  class TestManager < Lustra::Migration::Manager
    def initialize
      super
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

    it "run migrations apply_all multiple times" do
      temporary do
        Lustra::Migration::Manager.instance.reinit!
        # Ensure that multiple migration apply_all's can run without issue
        2.times { Lustra::Migration::Manager.instance.apply_all }
      end
    end
  end
end
