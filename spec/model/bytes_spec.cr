require "../spec_helper"

module BytesSpec
  class MessageData
    include Lustra::Model

    self.table = "bytea_spec_messages"

    column message_id : Int64, primary: true
    column raw : Bytes
    column attachment : Bytes?
  end

  private def self.with_messages_table(&)
    temporary do
      Lustra::SQL.execute(<<-SQL)
        CREATE TABLE bytea_spec_messages (
          message_id bigint PRIMARY KEY,
          raw bytea NOT NULL,
          attachment bytea
        )
        SQL
      yield
    end
  end

  describe "PostgreSQL bytea columns" do
    it "round-trips binary values and preserves the difference between empty and null" do
      with_messages_table do
        bytes = Bytes.new(256, &.to_u8)
        empty = Bytes.new(0)
        message = MessageData.create!(message_id: 1_i64, raw: bytes, attachment: nil)

        message.raw.should eq(bytes)
        MessageData.query.where(raw: bytes).first!.attachment.should be_nil

        message.raw = empty
        message.attachment = bytes
        message.save!

        found = MessageData.query.where { var("raw") == empty }.first!
        found.raw.should eq(empty)
        found.attachment.should eq(bytes)
      end
    end

    it "serializes the raw bytes as a Base64 JSON string" do
      bytes = Bytes[0_u8, 1_u8, 255_u8]
      message = MessageData.new({message_id: 1_i64, raw: bytes})

      JSON.parse(message.to_json)["raw"].as_s.should eq(Base64.strict_encode(bytes))
      MessageData.from_json(message.to_json).raw.should eq(bytes)
    end

    it "reads Base64 and null from model JSON" do
      message = MessageData.from_json(%({"message_id":1,"raw":"AAH/","attachment":null}))

      message.raw.should eq(Bytes[0_u8, 1_u8, 255_u8])
      message.attachment.should be_nil
    end

    it "decodes binary values when setting and resetting from JSON::Any" do
      message = MessageData.new
      message.set(JSON.parse(%({"raw":"AAH/","attachment":""})))
      message.raw.should eq(Bytes[0_u8, 1_u8, 255_u8])
      message.attachment.should eq(Bytes.new(0))

      message.reset(JSON.parse(%({"raw":"AA==","attachment":null})))
      message.raw.should eq(Bytes[0_u8])
      message.attachment.should be_nil
    end

    it "names the column when Base64 input is invalid" do
      invalid_json = %({"attachment":"===="})
      error = expect_raises(JSON::SerializableError, "Invalid Base64") do
        MessageData.from_json(invalid_json)
      end
      error.attribute.should eq("attachment")

      parsed = JSON.parse(invalid_json)
      expect_raises(ArgumentError, "Invalid Base64 for column 'attachment'") do
        MessageData.new.set(parsed)
      end
      expect_raises(ArgumentError, "Invalid Base64 for column 'attachment'") do
        MessageData.new.reset(parsed)
      end
    end

    it "serializes non-byte slices as JSON arrays" do
      Int32.slice(1, 2, 3).to_json.should eq("[1,2,3]")
    end

    it "reads back a stored PNG file byte for byte" do
      with_messages_table do
        original = File.read(File.join(__DIR__, "../data/bytea_fixture.png")).to_slice
        MessageData.create!(message_id: 1_i64, raw: original)

        stored = MessageData.find!(1_i64)
        stored.raw.should eq(original)
      end
    end
  end
end
