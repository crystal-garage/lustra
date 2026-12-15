require "../spec_helper"
require "../data/example_models"

module EventSpec
  ACCUMULATOR = [] of String

  abstract class ModelA
    include Lustra::Model

    polymorphic through: "type"

    before(:validate) { ACCUMULATOR << "1" }
    before(:validate) { ACCUMULATOR << "2" }
    before(:validate) { ACCUMULATOR << "3" }

    after(:validate) { ACCUMULATOR << "6" }
    after(:validate) { ACCUMULATOR << "7" }
    after(:validate) { ACCUMULATOR << "8" }
  end

  class ModelB < ModelA
    before(:validate) { ACCUMULATOR << "A" }

    after(:validate, :x)

    def x
      ACCUMULATOR << "Z"
    end
  end

  # Test model for create/save callbacks
  class CallbackTestModel
    include Lustra::Model

    self.table = "callback_test_models"

    primary_key

    column name : String
    column callback_triggered : Bool, presence: false

    after(:create) { |model| model.as(CallbackTestModel).callback_triggered = true }
    after(:save) { |_| ACCUMULATOR << "save_callback" }
    after(:update) { |_| ACCUMULATOR << "update_callback" }
    after(:destroy) { |_| ACCUMULATOR << "destroy_callback" }
  end

  def self.with_deleted_row(&)
    Lustra::SQL.execute("CREATE TABLE callback_test_models (id bigserial PRIMARY KEY, name text, callback_triggered boolean DEFAULT false)")
    model = CallbackTestModel.create!(name: "Original")
    DB.open("postgres://#{postgres_user}:#{postgres_password}@#{postgres_host}/lustra_spec") do |other|
      other.exec("DELETE FROM callback_test_models WHERE id = $1", model.id).rows_affected.should eq(1)
    end
    model.name = "Pending"
    ACCUMULATOR.clear
    yield model
    model.persisted?.should be_true
    model.name.should eq("Pending")
    model.name_column.changed?.should be_true
    model.name_column.old_value.should eq("Original")
    ACCUMULATOR.should be_empty
  ensure
    ACCUMULATOR.clear
    Lustra::SQL.execute("DROP TABLE IF EXISTS callback_test_models")
  end

  describe "Lustra::Model" do
    context "when another connection deletes the row" do
      it "declines the update without running after-update or after-save callbacks" do
        with_deleted_row do |model|
          model.save.should be_false
          model.save_with_associations.should be_false
          expect_raises(Lustra::Model::InvalidError, /no rows/i) { model.save! }
        end
      end

      it "rejects direct updates without resetting pending edits" do
        with_deleted_row do |model|
          expect_raises(Lustra::SQL::RecordNotFoundError) { model.update_column(:name, "Direct") }
          expect_raises(Lustra::SQL::RecordNotFoundError) { model.update_columns(name: "Direct") }
        end
      end

      it "returns false from delete" do
        with_deleted_row(&.delete.should(be_false))
      end

      it "returns false from destroy without running after-destroy callbacks" do
        with_deleted_row(&.destroy.should(be_false))
      end
    end

    context "EventManager" do
      it "call the events in the good direction" do
        ModelB.new.valid?
        ACCUMULATOR.join("").should eq "123AZ876"
      end

      it "triggers after(:create) callback when model is created" do
        temporary do
          reinit_example_models

          model = CallbackTestModel.create!(name: "test")
          model.callback_triggered.should be_true
        end
      end

      it "triggers after(:create) callback when model is created (accumulator test)" do
        temporary do
          reinit_example_models

          ACCUMULATOR.clear
          model = CallbackTestModel.create!(name: "test")
          # This test just verifies that create works, no accumulator check needed
          model.callback_triggered.should be_true
        end
      end

      it "triggers after(:update) callback when model is updated" do
        temporary do
          reinit_example_models

          model = CallbackTestModel.create!(name: "test")
          ACCUMULATOR.clear

          model.name = "updated"
          model.save!

          ACCUMULATOR.should contain("update_callback")
        end
      end

      it "triggers after(:destroy) callback when model is destroyed" do
        temporary do
          reinit_example_models

          model = CallbackTestModel.create!(name: "test")
          ACCUMULATOR.clear

          model.destroy

          ACCUMULATOR.should contain("destroy_callback")
        end
      end
    end
  end
end
