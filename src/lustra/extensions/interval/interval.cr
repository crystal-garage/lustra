# `Lustra::Interval` represents the "interval" object of PostgreSQL

# It can be converted automatically from/to a `interval` column.
#
# ## Usage example
#
# ```
# class MyModel
#   include Lustra::Model
#
#   column interval : Lustra::TimeInDay
# end
#
# interval = Lustra::Interval.new(60.days)
# record = MyModel.create!(interval: interval)
# ```
struct Lustra::Interval
  getter months : Int32 = 0
  getter days : Int32 = 0
  getter microseconds : Int64 = 0

  getter hours : Int32 = 0
  getter minutes : Int32 = 0
  getter seconds : Int32 = 0
  getter milliseconds : Int32 = 0

  def initialize(span : Time::Span)
    @days = (span.days || 0).to_i32
    @hours = span.hours || 0
    @minutes = span.minutes || 0
    @seconds = span.seconds || 0
    @milliseconds = span.milliseconds || 0
    # `Time::Span#microseconds` includes the milliseconds.
    @microseconds = span.microseconds.to_i64 - @milliseconds * 1_000
  end

  def initialize(span : Time::MonthSpan)
    @months = span.value.to_i32
  end

  # For `PG::Interval`
  def initialize(
    @months : Int32,
    @days : Int32,
    microseconds : Number,
  )
    @microseconds = (
      microseconds.to_i64 +
      milliseconds * 1_000_i64 +
      seconds * 1_000_000_i64 +
      minutes * 60_000_000_i64 +
      hours * 3_600_000_000_i64
    )
  end

  def initialize(
    @months : Int32 = 0,
    @days : Int32 = 0,
    @hours : Int32 = 0,
    @minutes : Int32 = 0,
    @seconds : Int32 = 0,
    @milliseconds : Int32 = 0,
    @microseconds : Int64 = 0,
  )
  end

  def initialize(io : IO)
    @microseconds = io.read_bytes(Int64, IO::ByteFormat::BigEndian)
    @days = io.read_bytes(Int32, IO::ByteFormat::BigEndian)
    @months = io.read_bytes(Int32, IO::ByteFormat::BigEndian)
  end

  def to_s(io : IO) : Nil
    first = true
    {
      {@months, "months"},
      {@days, "days"},
      {@hours, "hours"},
      {@minutes, "minutes"},
      {@seconds, "seconds"},
      {@milliseconds, "milliseconds"},
      {@microseconds, "microseconds"},
    }.each do |value, unit|
      next if value.zero?

      io << ' ' unless first
      io << value << ' ' << unit
      first = false
    end
    io << "0 seconds" if first
  end

  def to_json(json : JSON::Builder) : Nil
    json.string(to_s)
  end

  def to_sql
    Lustra::SQL.unsafe("INTERVAL #{Lustra::Expression[to_s]}")
  end

  def +(other : self)
    self.class.new(
      months: self.months + other.months,
      days: self.days + other.days,
      hours: self.hours + other.hours,
      minutes: self.minutes + other.minutes,
      seconds: self.seconds + other.seconds,
      milliseconds: self.milliseconds + other.milliseconds,
      microseconds: self.microseconds + other.microseconds
    )
  end

  def self.decode(x : Slice(UInt8))
    io = IO::Memory.new(x, false)

    new(io)
  end
end
