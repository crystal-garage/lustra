require "../spec_helper"

module PolymorphismSpec
  class ScopedRecord
    include Lustra::Model

    self.schema = "polymorphism_spec"
    self.table = "scoped_records"
    primary_key
    polymorphic through: "kind"
    column visible : Bool
    default_scope { where { visible == true } }
  end

  class ScopedChild < ScopedRecord
  end

  # MODELS POLYMORPHISM
  abstract class AbstractClass
    include Lustra::Model

    self.table = "polymorphs"

    polymorphic through: "type"

    column common_value : Int32

    abstract def print_value : String
  end

  # Non-polymorphic model
  class OtherModel
    include Lustra::Model
  end

  class ConcreteClass1 < AbstractClass
    column integer_value : Int32

    def print_value : String
      "#{integer_value}"
    end
  end

  class ConcreteClass2 < AbstractClass
    column string_value : String

    def print_value : String
      string_value
    end
  end

  class PolymorphicMigration4321
    include Lustra::Migration

    def change(dir)
      create_table "polymorphs" do |t|
        t.column "type", "text", index: true, null: false
        t.column "string_value", "text"
        t.column "integer_value", "integer"
        t.column "common_value", "integer", null: false
      end
    end
  end

  def self.reinit
    reinit_migration_manager
    PolymorphicMigration4321.new.apply
  end

  describe "Lustra::Model::IsPolymorphic" do
    it "keeps the configured schema and default scope for concrete bases and subclasses" do
      temporary do
        Lustra::SQL.execute <<-SQL
          CREATE SCHEMA polymorphism_spec;
          CREATE TABLE polymorphism_spec.scoped_records (id bigint PRIMARY KEY, kind text, visible boolean);
          CREATE TEMP TABLE scoped_records (LIKE polymorphism_spec.scoped_records);
          INSERT INTO polymorphism_spec.scoped_records VALUES
            (1, '#{ScopedRecord.name}', true), (2, '#{ScopedRecord.name}', false),
            (3, '#{ScopedChild.name}', true), (4, '#{ScopedChild.name}', false);
          INSERT INTO scoped_records VALUES
            (5, '#{ScopedRecord.name}', true), (6, '#{ScopedChild.name}', true);
          SQL

        ScopedRecord.query.map(&.id).should eq([1_i64])
        ScopedChild.query.map(&.id).should eq([3_i64])
        ScopedRecord.query.unscoped.map(&.id).sort!.should eq([1_i64, 2_i64])
        ScopedChild.query.unscoped.map(&.id).sort!.should eq([3_i64, 4_i64])
      end
    end

    it "has a field telling you if the model class is polymorphic" do
      AbstractClass.polymorphic?.should be_true
      ConcreteClass1.polymorphic?.should be_true
      ConcreteClass2.polymorphic?.should be_true
      OtherModel.polymorphic?.should be_false
    end

    it "properly save and load a concrete model" do
      temporary do
        reinit

        c = ConcreteClass1.new({common_value: 1})
        c.integer_value = 1
        c.save!

        AbstractClass.query.count.should eq 1
        AbstractClass.query.first!.is_a?(ConcreteClass1).should be_true
        AbstractClass.query.first!.print_value.should eq "1"
      end
    end

    it "filters the subclass using the type column" do
      temporary do
        reinit

        5.times { ConcreteClass1.create({integer_value: 1, common_value: 1}) }
        10.times { ConcreteClass2.create({string_value: "Yey", common_value: 1}) }

        ConcreteClass1.query.count.should eq 5

        ConcreteClass2.query.count.should eq 10
        AbstractClass.query.count.should eq 15
      end
    end

    it "loads the model correctly" do
      temporary do
        reinit

        5.times { ConcreteClass1.create({integer_value: 1, common_value: 1}) }
        10.times { ConcreteClass2.create({string_value: "Yey", common_value: 1}) }

        c1, c2 = 0, 0
        AbstractClass.query.each do |mdl|
          if mdl.is_a? ConcreteClass1
            c1 += 1
          elsif mdl.is_a? ConcreteClass2
            c2 += 1
          end
        end

        c1.should eq 5
        c2.should eq 10
      end
    end

    it "Test different constructors" do
      temporary do
        reinit

        # I had a bug in production application, which I cannot reproduce with specs.
        5.times { ConcreteClass1.new({integer_value: 1, common_value: 0}).save! }
        10.times { ConcreteClass2.new({"string_value" => "Yey", "common_value" => 1}).save! }

        json = JSON.parse(%({"string_value": "Yey", "common_value": -1}))
        10.times { ConcreteClass2.new(json).save! }

        ConcreteClass1.find(1).class.should eq ConcreteClass1
        AbstractClass.find(1).class.should eq ConcreteClass1
      end
    end

    it "call validators of both parent and children" do
      ConcreteClass1.new.save.should be_false
    end
  end
end
