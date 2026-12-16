require "./base"
require "base64"

class Lustra::Model::Converter::BytesConverter
  class InvalidBase64Error < ArgumentError
  end

  def self.to_column(value) : Bytes?
    case value
    when Bytes, Nil
      value
    when ::JSON::Any
      case raw = value.raw
      when Nil
        nil
      when String
        decode(raw)
      else
        raise ArgumentError.new("Cannot convert #{raw.class} to Bytes")
      end
    else
      raise ArgumentError.new("Cannot convert #{value.class} to Bytes")
    end
  end

  def self.from_json(pull : ::JSON::PullParser) : Bytes
    decode(pull.read_string)
  rescue e : InvalidBase64Error
    pull.raise(e.message.to_s)
  end

  private def self.decode(value : String) : Bytes
    unless value.bytesize.divisible_by?(4) && value.matches?(/\A[A-Za-z0-9+\/]*={0,2}\z/)
      raise InvalidBase64Error.new("Invalid Base64 for Bytes")
    end

    Base64.decode(value)
  rescue Base64::Error
    raise InvalidBase64Error.new("Invalid Base64 for Bytes")
  end

  def self.to_db(value : Bytes?) : Bytes?
    value
  end
end

Lustra::Model::Converter.add_converter("Bytes", Lustra::Model::Converter::BytesConverter)
Lustra::Model::Converter.add_converter("Slice(UInt8)", Lustra::Model::Converter::BytesConverter)
