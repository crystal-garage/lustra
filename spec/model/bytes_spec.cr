require "../spec_helper"

module BytesSpec
  class MessageData
    include Lustra::Model

    self.table = "bytea_spec_messages"

    column message_id : Int64, primary: true
    column raw : Bytes
    column attachment : Bytes?
  end

  describe "PostgreSQL bytea columns" do
    it "round-trips binary values and preserves the difference between empty and null" do
      temporary do
        Lustra::SQL.execute(<<-SQL)
          CREATE TABLE bytea_spec_messages (
            message_id bigint PRIMARY KEY,
            raw bytea NOT NULL,
            attachment bytea
          )
          SQL

        bytes = Bytes[0_u8, 39_u8, 92_u8, 128_u8, 255_u8]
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
  end
end
