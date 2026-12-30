require "../spec_helper"

module NotifySpec
  # Yields a channel with the payloads that PostgreSQL delivers.
  def self.listen(name : String, database : String = "lustra_spec", &)
    payloads = Channel(String).new(10)
    url = "postgres://#{postgres_user}:#{postgres_password}@#{postgres_host}/#{database}"
    listener = PG.connect_listen(url, name) { |notification| payloads.send(notification.payload) }
    yield payloads
  ensure
    listener.try &.close
  end

  def self.receive(payloads : Channel(String)) : String
    select
    when payload = payloads.receive
      payload
    when timeout(5.seconds)
      fail "No notification arrived"
    end
  end

  describe "Lustra::SQL.notify" do
    it "sends the payload to the listeners of the channel" do
      listen("Notify spec") do |payloads|
        Lustra::SQL.notify("Notify spec", "it's ? :here")
        Lustra::SQL.notify("Notify spec")

        receive(payloads).should eq("it's ? :here")
        receive(payloads).should eq("")
      end
    end

    it "drops the notification when the transaction rolls back" do
      listen("notify_spec") do |payloads|
        Lustra::SQL.transaction do
          Lustra::SQL.notify(:notify_spec, "rolled back")
          Lustra::SQL.rollback
        end
        Lustra::SQL.transaction { Lustra::SQL.notify(:notify_spec, "committed") }

        receive(payloads).should eq("committed")
      end
    end

    it "uses the given connection" do
      listen("notify_spec", database: "lustra_secondary_spec") do |payloads|
        Lustra::SQL.notify("notify_spec", "secondary", connection: "secondary")

        receive(payloads).should eq("secondary")
      end
    end
  end
end
