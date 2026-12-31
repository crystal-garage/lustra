require "../spec_helper"
require "../data/example_models"

module SaveRollbackSpec
  def self.fail_next_callback(employee : Employee, event : Symbol, &)
    fail_next = true
    callback = ->(model : Lustra::Model) do
      if model.same?(employee) && fail_next
        fail_next = false
        raise "after_#{event} failed"
      end
      nil
    end
    Employee.after(event, &callback)
    yield
  ensure
    Lustra::Model::EventManager::EVENT_CALLBACKS[{Employee.name, :after, event}]?.try(&.delete(callback))
  end

  def self.fail_save_after_building_post(user : User)
    callback = ->(model : Lustra::Model) do
      if model.same?(user)
        user.posts.build(title: "Discarded")
        raise "before_save failed"
      end
      nil
    end
    User.before(:save, &callback)
    expect_raises(Exception, "before_save failed") { user.save! }
  ensure
    Lustra::Model::EventManager::EVENT_CALLBACKS[{User.name, :before, :save}]?.try(&.delete(callback))
  end

  describe "model state after a deletion rolls back" do
    {% for operation in [:delete, :destroy] %}
      it {{ "restores pending edits after rolling back #{operation.id}" }} do
        Lustra::SQL.execute("CREATE TABLE employees (id serial PRIMARY KEY, name text NOT NULL)")
        employee = Employee.create!(name: "John")
        employee.name = "Jane"

        Lustra::SQL.transaction do
          employee.{{ operation.id }}.should be_true
          employee.persisted?.should be_false
          Lustra::SQL.rollback
        end

        Employee.find!(employee.id).name.should eq("John")
        employee.persisted?.should be_true
        employee.name.should eq("Jane")
        employee.name_column.changed?.should be_true
        employee.name_column.old_value.should eq("John")
        employee.save!
        Employee.find!(employee.id).name.should eq("Jane")
      ensure
        Lustra::SQL.execute("DROP TABLE employees")
      end
    {% end %}
  end

  describe "model state after a save callback rolls back" do
    it "discards posts built by a failed callback when the queue was empty" do
      temporary do
        reinit_example_models
        user = User.create!(first_name: "John")

        fail_save_after_building_post(user)

        user.has_built_associations?.should be_false
        user.save!
        Post.query.count.should eq(0)
      end
    end

    it "keeps only the posts queued before the failed save" do
      temporary do
        reinit_example_models
        user = User.create!(first_name: "John")
        pending = user.posts.build(title: "Pending")

        fail_save_after_building_post(user)

        user.save!
        pending.persisted?.should be_true
        Post.query.map(&.title).should eq(["Pending"])
      end
    end

    # Avoid `temporary`: save must own the transaction that gets rolled back.
    it "keeps a new record unpersisted when its insert is rolled back" do
      Lustra::SQL.execute("CREATE TABLE employees (id serial PRIMARY KEY, name text NOT NULL)")
      employee = Employee.new({name: "John"})

      fail_next_callback(employee, :create) do
        expect_raises(Exception, "after_create failed") { employee.save! }

        Employee.query.count.should eq(0)
        employee.persisted?.should be_false
        employee.id_column.defined?.should be_false
        employee.name.should eq("John")
        employee.name_column.changed?.should be_true
        employee.name_column.old_value.should eq(Lustra::Model::Column::UNKNOWN)
      end
    ensure
      Lustra::SQL.execute("DROP TABLE employees")
    end

    it "can retry an insert and an update when after(:save) raises" do
      Lustra::SQL.execute("CREATE TABLE employees (id serial PRIMARY KEY, name text NOT NULL)")
      employee = Employee.new({name: "John"})

      fail_next_callback(employee, :save) do
        expect_raises(Exception, "after_save failed") { employee.save! }
        Employee.query.count.should eq(0)
        employee.persisted?.should be_false
        employee.id_column.defined?.should be_false
        employee.save!
      end

      employee.name = "Jane"
      fail_next_callback(employee, :save) do
        expect_raises(Exception, "after_save failed") { employee.save! }
        Employee.find!(employee.id).name.should eq("John")
        employee.persisted?.should be_true
        employee.name_column.changed?.should be_true
        employee.saved_changes["name"].should eq({nil, "John"}) # From the insert, not from the failed update
        employee.save!
        Employee.find!(employee.id).name.should eq("Jane")
      end
    ensure
      Lustra::SQL.execute("DROP TABLE employees")
    end

    it "inserts a new record when retrying a rolled-back save" do
      Lustra::SQL.execute("CREATE TABLE employees (id serial PRIMARY KEY, name text NOT NULL)")
      employee = Employee.new({name: "John"})

      fail_next_callback(employee, :create) do
        expect_raises(Exception, "after_create failed") { employee.save! }
        Employee.query.count.should eq(0)

        employee.save!

        Employee.query.count.should eq(1)
        Employee.find!(employee.id).name.should eq("John")
      end
    ensure
      Lustra::SQL.execute("DROP TABLE employees")
    end
  end
end
