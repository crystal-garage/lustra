require "../../spec_helper"
require "json"

module JSONConverterSpec
  # Example found here:
  #   https://codeblogmoney.com/json-example-with-data-types-including-json-array/
  JSON_DATA_SAMPLE = <<-JSON
    {
      "Actors": [
        {
          "name": "Tom Cruise",
          "age": 56,
          "Born At": "Syracuse, NY",
          "Birthdate": "July 3, 1962",
          "photo": "https://jsonformatter.org/img/tom-cruise.jpg",
          "wife": null,
          "weight": 67.5,
          "hasChildren": true,
          "hasGreyHair": false,
          "children": [
            "Suri",
            "Isabella Jane",
            "Connor"
          ]
        },
        {
          "name": "Robert Downey Jr.",
          "age": 53,
          "Born At": "New York City, NY",
          "Birthdate": "April 4, 1965",
          "photo": "https://jsonformatter.org/img/Robert-Downey-Jr.jpg",
          "wife": "Susan Downey",
          "weight": 77.1,
          "hasChildren": true,
          "hasGreyHair": false,
          "children": [
            "Indio Falconer",
            "Avri Roel",
            "Exton Elias"
          ]
        }
      ]
    }
    JSON

  class Actor
    include JSON::Serializable

    @[JSON::Field]
    property name : String

    @[JSON::Field]
    property age : Int8

    @[JSON::Field(key: "Born At")]
    property born_at : String

    @[JSON::Field(key: "Birthdate")]
    property born_date : String

    @[JSON::Field]
    property photo : String

    @[JSON::Field]
    property wife : String?

    @[JSON::Field]
    property weight : Float64

    @[JSON::Field(key: "hasChildren")]
    property? has_children : Bool

    @[JSON::Field(key: "hasGreyHair")]
    property? has_grey_hair : Bool

    @[JSON::Field]
    property children : Array(String)
  end

  class Data
    include JSON::Serializable

    @[JSON::Field(key: "Actors")]
    property actors : Array(Actor)
  end

  class JsonConverterSpec14
    include Lustra::Migration

    def change(dir)
      create_table "json_models" do |t|
        t.column "actor", "jsonb", null: false, index: true
        t.column "stunt", "jsonb"
        t.column "details", "jsonb"
      end
    end
  end

  class JsonModel
    include ::Lustra::Model

    self.table = "json_models"

    primary_key

    column actor : Actor
    column stunt : Actor?
    column details : JSON::Any?
  end

  describe "Lustra::Model::Converter::JSON::AnyConverter" do
    it "converts from JSON::Any" do
      json_any = JSON.parse(JSON_DATA_SAMPLE)
      converter = Lustra::Model::Converter::JSON::AnyConverter

      converter.to_column(JSON_DATA_SAMPLE).should eq(json_any)
    end

    it "converts JSON-serializable Crystal collections" do
      converter = Lustra::Model::Converter::JSON::AnyConverter

      hash = {"tags" => ["crystal", "orm"]}
      converter.to_column(hash).should eq(JSON.parse(hash.to_json))

      array = [1, 2, 3]
      converter.to_column(array).should eq(JSON.parse(array.to_json))

      tuple = {enabled: true, count: 2}
      converter.to_column(tuple).should eq(JSON.parse(tuple.to_json))
    end

    it "saves nil as NULL and keeps a JSON null" do
      temporary do
        reinit_migration_manager
        JsonConverterSpec14.new.apply

        actor = Data.from_json(JSON_DATA_SAMPLE).actors.first
        model = JsonModel.create!({actor: actor, stunt: actor, details: JSON.parse("1")})

        model.update!(details: JSON::Any.new(nil))
        JsonModel.query.where(details: nil).count.should eq(0)

        model.update!(stunt: nil, details: nil)
        JsonModel.query.where(stunt: nil, details: nil).count.should eq(1)

        model = JsonModel.query.first!
        model.stunt.should be_nil
        model.details.should be_nil
      end
    end

    it "converts using json_serializable_converter" do
      temporary do
        reinit_migration_manager
        JsonConverterSpec14.new.apply

        d = Data.from_json(JSON_DATA_SAMPLE)

        d.actors.each do |actor|
          JsonModel.create!({actor: actor})
        end

        model = JsonModel.query.first!

        actor = model.actor
        actor.name = "Tommy Cruise"
        model.actor_column.dirty!
        model.save!

        tommy = JsonModel.query.where { var("actor").jsonb("children").contains?("Suri") }.first!
        tommy.actor.name.should eq("Tommy Cruise")

        actor.name = "Tom"
        model.update_column(:actor, actor)
        model.actor_column.changed?.should be_false
        model.reload.actor.name.should eq("Tom")

        actor.name = "Thomas"
        model.update_columns(actor: actor)
        model.actor_column.changed?.should be_false
        model.reload.actor.name.should eq("Thomas")
      end
    end
  end
end

Lustra.json_serializable_converter(JSONConverterSpec::Actor)
