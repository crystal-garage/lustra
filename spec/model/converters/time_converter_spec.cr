require "../../spec_helper"

module TimeConverterSpec
  describe "Lustra::Model::Converter::TimeConverter" do
    it "converts nil" do
      converter = Lustra::Model::Converter::TimeConverter
      converter.to_column(nil).should be_nil
    end

    it "converts a time object" do
      converter = Lustra::Model::Converter::TimeConverter
      time_obj = Time.local
      converter.to_column(time_obj).should eq(time_obj)
    end

    it "converts date formated like 2020-02-22 09:11:42.476953" do
      converter = Lustra::Model::Converter::TimeConverter
      example_date = "2020-02-22 09:11:42.476953"
      time_obj = Time.local(2020, 2, 22, 9, 11, 42, nanosecond: 476_953_000)
      converter.to_column(example_date).should eq(time_obj)
    end

    it "converts date formated like 2020-02-22T09:11:42.476953Z" do
      converter = Lustra::Model::Converter::TimeConverter
      example_date = "2020-02-22T09:11:42.476953Z"
      time_obj = Time.parse(example_date, "%FT%X.%6NZ", Time::Location::UTC)
      converter.to_column(example_date).should eq(time_obj)
    end

    it "converts date formated like 2020-02-22T09:11:42Z" do
      converter = Lustra::Model::Converter::TimeConverter
      example_date = "2020-02-22T09:11:42Z"
      time_obj = Time.parse(example_date, "%FT%XZ", Time::Location::UTC)
      converter.to_column(example_date).should eq(time_obj)
    end

    it "converts date formated like 2020-02-24T11:05:28+07:00" do
      converter = Lustra::Model::Converter::TimeConverter
      example_date = "2020-02-24T11:05:28+07:00"
      time_obj = Time.parse!(example_date, "%FT%X%z")
      converter.to_column(example_date).should eq(time_obj)
    end

    it "converts date formated like 2020-02-11T17:54:49.000Z" do
      converter = Lustra::Model::Converter::TimeConverter
      example_date = "2020-02-11T17:54:49.000Z"
      time_obj = Time.parse(example_date, "%FT%X.%LZ", Time::Location::UTC)
      converter.to_column(example_date).should eq(time_obj)
    end
  end
  describe "Lustra::Model::Converter::BigDecimal" do
    converter = Lustra::Model::Converter::BigDecimalConverter

    it "converts to column" do
      converter.to_column(BigDecimal.new(42.0123))
        .should eq(BigDecimal.new(BigInt.new(420123), 4))

      converter.to_column(BigDecimal.new("42_42_42_24.0123_456_789"))
        .should eq(BigDecimal.new(BigInt.new(424242240123456789), 10))

      converter.to_column(BigDecimal.new("-0.1029387192083710928371092837019283701982370918237"))
        .should eq(BigDecimal.new(BigInt.new("-1029387192083710928371092837019283701982370918237".to_big_i), 49))
    end

    it "converts to db" do
      converter.to_db(BigDecimal.new(42.0123))
        .should eq(BigDecimal.new(BigInt.new(420123), 4))

      converter.to_db(BigDecimal.new("42_42_42_24.0123_456_789"))
        .should eq(BigDecimal.new(BigInt.new(424242240123456789), 10))

      converter.to_db(BigDecimal.new("-0.1029387192083710928371092837019283701982370918237"))
        .should eq(BigDecimal.new(BigInt.new("-1029387192083710928371092837019283701982370918237".to_big_i), 49))
    end
  end
end
