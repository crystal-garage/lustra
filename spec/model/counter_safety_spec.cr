require "../spec_helper"

module CounterSafetySpec
  QUERIES = {} of Fiber => Array(String)

  def self.capture_queries(&)
    queries = [] of String
    QUERIES[Fiber.current] = queries
    yield
    queries
  ensure
    QUERIES.delete(Fiber.current)
  end

  class Parent
    include Lustra::Model

    self.table = "counter_safety_parents"

    column id : String, primary: true
    column children_count : Int32, presence: false
    column backups_count : Int32, presence: false
    column label : String?
  end

  class Child
    include Lustra::Model

    self.table = "counter_safety_children"

    column id : Int32, primary: true, presence: false

    belongs_to owner : Parent,
      foreign_key: "parent_id",
      foreign_key_type: String,
      counter_cache: :children_count
  end

  class ArchivedChild
    include Lustra::Model

    self.schema = "counter_archive"
    self.table = "counter_safety_children"
    column id : Int32, primary: true, presence: false
    belongs_to parent : Parent, foreign_key_type: String, counter_cache: :children_count
  end

  class OptionalChild
    include Lustra::Model

    self.table = "counter_safety_children"

    column id : Int32, primary: true, presence: false

    belongs_to owner : Parent?,
      foreign_key: "parent_id",
      foreign_key_type: String,
      counter_cache: :children_count
  end

  class TypedChild
    include Lustra::Model

    self.table = "counter_safety_children"
    column id : Int32, primary: true, presence: false
    polymorphic through: "type"
    belongs_to parent : Parent, foreign_key_type: String, counter_cache: :children_count
  end

  class WithBackup < TypedChild
    belongs_to backup : Parent?, foreign_key_type: String, counter_cache: :backups_count
  end

  class Grandchild < WithBackup
  end

  class SharedCounter < TypedChild
    belongs_to other : Parent, foreign_key_type: String, counter_cache: :children_count
  end

  class WithoutCounter < TypedChild
    belongs_to parent : Parent, foreign_key_type: String
  end

  class RedirectedCounter < TypedChild
    belongs_to parent : Parent, foreign_key_type: String, counter_cache: :backups_count
  end

  abstract class UncountedChild
    include Lustra::Model

    self.table = "counter_safety_children"
    column id : Int32, primary: true, presence: false
    polymorphic through: "type"
    belongs_to parent : Parent, foreign_key_type: String
  end

  class WithCounter < UncountedChild
    belongs_to parent : Parent, foreign_key_type: String, counter_cache: :children_count
  end

  class SecondaryParent
    include Lustra::Model

    self.table = "counter_safety_parents"
    self.connection = "secondary"

    column id : String, primary: true
    column children_count : Int32, presence: false
  end

  def self.create_tables
    Lustra::SQL.execute(<<-SQL)
      CREATE TABLE counter_safety_parents (
        id text PRIMARY KEY,
        children_count integer NOT NULL DEFAULT 0,
        backups_count integer NOT NULL DEFAULT 0,
        label text
      )
      SQL
    Lustra::SQL.execute(<<-SQL)
      CREATE TABLE counter_safety_children (
        id serial PRIMARY KEY,
        parent_id text NOT NULL,
        backup_id text,
        other_id text,
        type text
      )
      SQL
  end

  def self.drop_tables
    Lustra::SQL.execute("DROP TABLE IF EXISTS counter_safety_children")
    Lustra::SQL.execute("DROP TABLE IF EXISTS counter_safety_parents")
  end

  describe "counter helpers" do
    it "maintains a counter enabled by a subclass on an inherited association" do
      temporary do
        create_tables
        first = Parent.create!(id: "first")
        second = Parent.create!(id: "second")
        child = WithCounter.create!(parent: first)
        first.reload.children_count.should eq(1)

        child.parent = second
        child.save!
        first.reload.children_count.should eq(0)
        second.reload.children_count.should eq(1)

        child.destroy.should be_true
        second.reload.children_count.should eq(0)
      end
    end

    it "leaves counters unchanged when a subclass disables an inherited counter" do
      temporary do
        create_tables
        first = Parent.create!(id: "first", children_count: 2)
        second = Parent.create!(id: "second", children_count: 3)
        child = WithoutCounter.create!(parent: first)
        first.reload.children_count.should eq(2)

        child.parent = second
        child.save!
        first.reload.children_count.should eq(2)
        second.reload.children_count.should eq(3)

        child.destroy.should be_true
        second.reload.children_count.should eq(3)
      end
    end

    it "keeps sibling associations separate and loads concrete base records" do
      temporary do
        create_tables
        parent = Parent.create!(id: "parent")
        base = TypedChild.create!(parent: parent)
        WithBackup.create!(parent: parent, backup: parent)

        TypedChild.query.dup.map(&.id).should eq([base.id])
        TypedChild.new.responds_to?(:backup).should be_false
        SharedCounter.new.responds_to?(:backup).should be_false
        WithBackup.new.responds_to?(:other).should be_false
      end
    end

    it "updates each inherited counter once across three levels and clears cached parents" do
      temporary do
        create_tables
        first = Parent.create!(id: "first")
        second = Parent.create!(id: "second")
        Grandchild.create!(parent: first, backup: second)
        first.reload.children_count.should eq(1)
        second.reload.backups_count.should eq(1)

        child = Grandchild.query.with_parent.with_backup.first!
        child.parent.id.should eq(first.id)
        child.backup!.id.should eq(second.id)
        child.parent = second
        child.backup = nil
        child.reload
        child.parent.id.should eq(first.id)
        child.backup!.id.should eq(second.id)

        child.parent = second
        child.backup = nil
        child.save!
        first.reload.children_count.should eq(0)
        second.reload.children_count.should eq(1)
        second.backups_count.should eq(0)
        child.destroy
        second.reload.children_count.should eq(0)
      end
    end

    it "combines counts from different schemas in either argument order with one parent update" do
      temporary do
        create_tables
        Lustra::SQL.execute <<-SQL
          CREATE SCHEMA counter_archive;
          CREATE TABLE counter_archive.counter_safety_children (LIKE counter_safety_children INCLUDING DEFAULTS);
          SQL
        parent = Parent.create!(id: "parent")
        2.times { Child.create!(owner: parent) }
        ArchivedChild.create!(parent: parent)
        parent.update!(children_count: 99)

        queries = capture_queries { Parent.reset_counters(parent.id, Child, ArchivedChild) }
        parent.reload.children_count.should eq(3)
        queries.count(&.starts_with?(%(UPDATE "counter_safety_parents"))).should eq(1)

        parent.reset_counters(ArchivedChild, Child, Child)
        parent.children_count.should eq(3)
      end
    end

    it "validates every requested model before querying or updating counters" do
      queries = capture_queries do
        expect_raises(Exception, "Counter cache for #{WithoutCounter.name} not found") do
          Parent.reset_counters("parent", Child, WithoutCounter)
        end
      end
      queries.should be_empty
    end

    it "excludes subclasses that disabled a counter when resetting the base model" do
      temporary do
        create_tables
        parent = Parent.create!(id: "parent")
        TypedChild.create!(parent: parent)
        WithoutCounter.create!(parent: parent)
        parent.reload.children_count.should eq(1)

        parent.reset_counters(TypedChild)
        parent.children_count.should eq(1)
      end
    end

    it "counts inherited and redirected counters by type without counting overlapping models twice" do
      temporary do
        create_tables
        parent = Parent.create!(id: "parent")
        TypedChild.create!(parent: parent)
        Grandchild.create!(parent: parent, backup: nil)
        RedirectedCounter.create!(parent: parent)
        parent.update!(children_count: 99, backups_count: 99)

        parent.reset_counters(TypedChild, Grandchild, RedirectedCounter)
        parent.children_count.should eq(2)
        parent.backups_count.should eq(1)
      end
    end

    it "combines contributing types from separate hierarchies sharing a table" do
      temporary do
        create_tables
        parent = Parent.create!(id: "parent")
        TypedChild.create!(parent: parent)
        WithCounter.create!(parent: parent)
        WithoutCounter.create!(parent: parent)

        parent.reset_counters(TypedChild, WithCounter)
        parent.children_count.should eq(2)
        parent.reset_counters(WithCounter, TypedChild)
        parent.children_count.should eq(2)
      end
    end

    it "counts an inherited foreign key once and keeps distinct keys on the same table" do
      temporary do
        create_tables
        parent = Parent.create!(id: "parent")
        TypedChild.create!(parent: parent)
        SharedCounter.create!(parent: parent, other: parent)
        parent.update!(children_count: 99)

        parent.reset_counters(SharedCounter, TypedChild)
        parent.children_count.should eq(3)
      end
    end

    it "resets both counters for one child model even when one association has no rows" do
      temporary do
        create_tables
        parent = Parent.create!(id: "quoted'id")
        2.times { WithBackup.create!(parent: parent, backup: nil) }
        parent.update!(children_count: 99, backups_count: 99)

        parent.reset_counters(WithBackup)
        parent.children_count.should eq(2)
        parent.backups_count.should eq(0)
      end
    end

    it "counts both references to the same parent when resetting a shared counter" do
      temporary do
        create_tables
        parent = Parent.create!(id: "parent")
        child = SharedCounter.create!(parent: parent, other: parent)
        parent.reload.children_count.should eq(2)
        parent.update!(children_count: 99)

        Parent.reset_counters(parent.id, SharedCounter)
        parent.reload.children_count.should eq(2)
        child.destroy
        parent.reload.children_count.should eq(0)
      end
    end

    it "moves the stored parent's count even when a stale copy changes the foreign key" do
      temporary do
        create_tables
        first = Parent.create!(id: "first'id")
        second = Parent.create!(id: "second'id")
        third = Parent.create!(id: "third'id")
        child = Child.create!(owner: first)
        stale = Child.find!(child.id)

        child.owner = second
        child.save!
        first.reload.children_count.should eq(0)
        second.reload.children_count.should eq(1)

        stale.update!(parent_id: third.id)
        [first, second, third].each do |parent|
          parent.reload.children_count.should eq(Child.query.where(parent_id: parent.id).count)
        end
      end
    end

    it "adjusts only the non-nil side of an optional association" do
      temporary do
        create_tables
        Lustra::SQL.execute("ALTER TABLE counter_safety_children ALTER COLUMN parent_id DROP NOT NULL")
        parent = Parent.create!(id: "parent")
        child = OptionalChild.create!(parent_id: nil)

        child.owner = parent
        child.save!
        parent.reload.children_count.should eq(1)
        child.owner = nil
        child.save!
        parent.reload.children_count.should eq(0)
      end
    end

    it "does not write counters when the parent stays the same" do
      temporary do
        create_tables
        parent = Parent.create!(id: "parent")
        child = Child.create!(owner: parent).reload
        child.parent_id_column.dirty!
        queries = capture_queries { child.save! }

        queries.any?(&.starts_with?(%(UPDATE "counter_safety_children"))).should be_true
        queries.none?(&.starts_with?(%(UPDATE "counter_safety_parents"))).should be_true
        parent.reload.children_count.should eq(1)
      end
    end

    it "rolls back the child and both counters together" do
      temporary do
        create_tables
        first = Parent.create!(id: "first")
        second = Parent.create!(id: "second")
        child = Child.create!(owner: first)

        Lustra::SQL.with_savepoint do
          child.update!(parent_id: second.id)
          first.reload.children_count.should eq(0)
          second.reload.children_count.should eq(1)
          Lustra::SQL.rollback
        end

        child.reload.parent_id.should eq(first.id)
        first.reload.children_count.should eq(1)
        second.reload.children_count.should eq(0)
      end
    end

    it "raises without changing local state when the persisted row no longer exists" do
      temporary do
        create_tables
        parent = Parent.create!(id: "deleted", children_count: 5)
        Parent.query.where(id: parent.id).delete_all
        parent.label = "Pending edit"

        expect_raises(Lustra::SQL::RecordNotFoundError) { parent.increment!(:children_count) }

        parent.children_count.should eq(5)
        parent.label_column.changed?.should be_true
      end
    end

    it "increments a quoted primary key in one statement and preserves pending edits" do
      temporary do
        create_tables
        parent = Parent.create!(id: "quoted'id", children_count: 0)

        parent.label = "Pending edit"
        # The persisted counter is the starting value, even with a local edit.
        parent.children_count = 10
        queries = capture_queries { parent.increment!(:children_count, 3) }

        parent.children_count.should eq(3)
        parent.label.should eq("Pending edit")
        parent.label_column.changed?.should be_true
        parent.children_count_column.changed?.should be_false
        Parent.find!("quoted'id").children_count.should eq(3)
        queries.size.should eq(1)
        queries.first.should match(/\AUPDATE .* RETURNING /)
      end
    end

    it "decrements a counter in one statement" do
      temporary do
        create_tables
        parent = Parent.create!(id: "quoted'id", children_count: 5)
        queries = capture_queries { parent.decrement!(:children_count, 2) }

        parent.children_count.should eq(3)
        Parent.find!("quoted'id").children_count.should eq(3)
        queries.size.should eq(1)
        queries.first.should match(/\AUPDATE .* RETURNING /)
      end
    end

    it "increments in one statement on the model's named connection" do
      Lustra::SQL.transaction("secondary") do
        Lustra::SQL.execute("secondary", "CREATE TABLE counter_safety_parents (id text PRIMARY KEY, children_count integer NOT NULL DEFAULT 0)")
        parent = SecondaryParent.create!(id: "quoted'id", children_count: 4)
        queries = capture_queries { parent.increment!(:children_count, 2) }

        parent.children_count.should eq(6)
        SecondaryParent.find!("quoted'id").children_count.should eq(6)
        queries.size.should eq(1)
        queries.first.should match(/\AUPDATE .* RETURNING /)
        Lustra::SQL.rollback
      end
    end

    it "increments a model with a quoted string primary key" do
      drop_tables
      create_tables

      begin
        parent = Parent.create!(id: "quoted'id", children_count: 0)
        parent.increment!(:children_count)

        parent.children_count.should eq(1)
        Parent.find!("quoted'id").children_count.should eq(1)
      ensure
        drop_tables
      end
    end

    it "resets counters for a quoted string primary key" do
      drop_tables
      create_tables

      begin
        parent = Parent.create!(id: "quoted'id", children_count: 0)
        Lustra::SQL.insert_into("counter_safety_children", {parent_id: parent.id}).execute

        parent.reset_counters(Child)

        parent.children_count.should eq(1)
        Parent.find!("quoted'id").children_count.should eq(1)
      ensure
        drop_tables
      end
    end

    it "updates counter caches for a quoted string primary key" do
      drop_tables
      create_tables

      begin
        parent = Parent.create!(id: "quoted'id", children_count: 0)
        Child.create!(owner: parent)

        parent.reload.children_count.should eq(1)
      ensure
        drop_tables
      end
    end
  end
end

module Lustra::SQL::Logger
  def log_query(sql, &)
    CounterSafetySpec::QUERIES[Fiber.current]?.try(&.push(sql.to_s))
    previous_def(sql) { yield }
  end
end
