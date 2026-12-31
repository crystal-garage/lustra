require "log/spec"
require "../spec_helper"

private class MessageLessSQLLogError < Exception
end

describe Lustra::SQL::Logger do
  it "shows long query times in minutes and seconds" do
    Lustra::SQL::Logger.display_time(90.4).should eq("01mn30s")
    Lustra::SQL::Logger.display_time(605.0).should eq("10mn05s")
  end

  it "includes the original exception type and message" do
    cause = Exception.new("connection failed")

    error = expect_raises(Lustra::SQL::Error) do
      Lustra::SQL.log_query("SELECT 1") { raise cause }
    end

    error.message.should eq("Exception: connection failed")
    error.cause.should be(cause)
  end

  it "includes the original exception type when its message is nil" do
    cause = MessageLessSQLLogError.new

    error = expect_raises(Lustra::SQL::Error) do
      Lustra::SQL.log_query("SELECT 1") { raise cause }
    end

    error.message.should eq("MessageLessSQLLogError")
    error.cause.should be(cause)
  end

  it "keeps the SQL and its values out of the message" do
    sql = Lustra::SQL.select.from("missing_table").where(token: "secret").to_sql

    error = expect_raises(Lustra::SQL::Error) { Lustra::SQL.execute(sql) }

    error.sql.should eq(sql)
    error.inspect_with_backtrace.should_not contain("secret")
  end

  it "logs a failed query at the debug level" do
    Log.capture("lustra.*", :debug) do |logs|
      expect_raises(Lustra::SQL::Error) { Lustra::SQL.execute("SELECT missing_column") }

      logs.check(:debug, /missing_column/)
    end
  end
end
