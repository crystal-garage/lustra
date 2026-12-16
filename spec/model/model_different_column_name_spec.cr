require "../spec_helper"

module ModelDifferentColumnNameSpec
  class MappedOwner
    include Lustra::Model

    column key : Int32, primary: true, column_name: "OwnerKey"
    column label : String?, column_name: "OwnerLabel"
  end

  class Brand
    include Lustra::Model

    primary_key
    column name : String, column_name: "brand_name"
    self.table = "brands"
  end

  class ModelDifferentColumnNameSpecMigration8273
    include Lustra::Migration

    def change(dir)
      create_table "brands" do |t|
        t.column "brand_name", "string"

        t.timestamps
      end
    end
  end

  def self.reinit
    reinit_migration_manager
    ModelDifferentColumnNameSpecMigration8273.new.apply
  end

  describe "Lustra::Model" do
    context "Column definition" do
      it "uses the mapped JSON key and distinguishes omitted fields from explicit nulls" do
        owner = MappedOwner.from_json(%({"OwnerKey":7,"OwnerLabel":"Tom"}))
        owner.key.should eq(7)
        owner.label.should eq("Tom")

        owner.set_from_json(%({"OwnerKey":8}))
        owner.key.should eq(8)
        owner.label.should eq("Tom")
        owner.set_from_json(%({"OwnerLabel":null}))
        owner.label.should be_nil
        owner.key.should eq(8)
      end

      it "define properties in the model with a name different of the column name in PG" do
        # Here the column "name" is linked to "brand_name" in postgreSQL
        temporary do
          reinit

          Brand.create! name: "Nike"
          Brand.query.first!.name.should eq "Nike"
          Brand.query.where(brand_name: "Nike").count.should eq 1
        end
      end
    end
  end
end
