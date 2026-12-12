require "./base"

class Lustra::Model::Converter::BytesConverter
  def self.to_column(value) : Bytes?
    case value
    when Bytes, Nil
      value
    else
      raise ArgumentError.new("Cannot convert #{value.class} to Bytes")
    end
  end

  def self.to_db(value : Bytes?) : Bytes?
    value
  end
end

Lustra::Model::Converter.add_converter("Bytes", Lustra::Model::Converter::BytesConverter)
Lustra::Model::Converter.add_converter("Slice(UInt8)", Lustra::Model::Converter::BytesConverter)
