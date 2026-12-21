module IoT
  # The connection to the network or to a gateway. A subclass gives the
  # methods below. The application selects one, such as IoT::WiFiLink.
  class Link
    # A short name for a message, such as "WiFi"
    def name
      "link"
    end

    def connected?
      raise AbstractMethodError, "#{self.class}#connected? is not implemented"
    end

    # Try to connect one time. Return true if the link is up. Do not retry:
    # LinkKeeper retries with a backoff.
    def connect
      raise AbstractMethodError, "#{self.class}#connect is not implemented"
    end

    # The longest time in seconds that connect can take
    def time_limit
      60
    end
  end

  # Keeps a link up. If the link goes down, it connects again after a wait
  # that grows from 1 minute to 10 minutes.
  #
  #   keeper = IoT::LinkKeeper.new(link, clock) { health.link_down += 1 }
  #   send_messages if keeper.keep
  #
  # The block runs each time that the link goes down.
  class LinkKeeper
    attr_reader :link

    # clock: an object with uptime (seconds)
    # heartbeat: the Heartbeat of the task that calls keep, or nil. keep gives
    #   the task more time while connect runs.
    # task, limit: the name of the task and its usual limit in the heartbeat
    def initialize(link, clock, heartbeat: nil, task: "main", limit: 120, backoff: nil, &on_down)
      @link = link
      @clock = clock
      @heartbeat = heartbeat
      @task = task
      @limit = limit
      @backoff = backoff || Backoff.new
      @on_down = on_down
      @was_connected = false
    end

    # Return true if the link is up
    def keep
      link = @link
      if link.connected?
        @was_connected = true
        @backoff.reset
        return true
      end
      if @was_connected
        @was_connected = false
        on_down = @on_down
        on_down.call if on_down
      end
      return false unless @backoff.ready?(@clock.uptime)
      beat(link.time_limit + @limit)
      begin
        link.connect
      rescue => e
        puts "#{link.name} error: #{e.message}"
      end
      beat(@limit)
      if link.connected?
        @was_connected = true
        return true
      end
      @backoff.fail(@clock.uptime)
      false
    end

    private

    def beat(limit)
      heartbeat = @heartbeat
      heartbeat.beat(@task, @clock.uptime, limit) if heartbeat
    end
  end
end
