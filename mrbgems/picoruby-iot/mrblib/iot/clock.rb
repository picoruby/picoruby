module IoT
  # A source of the current time. A subclass gives fetch.
  class TimeSource
    # Return the epoch seconds, or nil
    def fetch
      raise NotImplementedError, "#{self.class}#fetch is not implemented"
    end

    # The longest time in seconds that fetch can take
    def time_limit
      15
    end
  end

  # The time from an NTP server. It needs picoruby-net-ntp in the build config.
  class NtpTime < TimeSource
    def initialize(host: "pool.ntp.org", timeout: 10)
      @host = host
      @timeout = timeout
    end

    def fetch
      time = Net::NTP.get(@host, 123, @timeout)
      time.is_a?(Integer) ? time : nil
    end

    def time_limit
      @timeout + 5
    end
  end

  # The clock of the device. After a reset, the clock is near 1970 until
  # sync sets it.
  class Clock
    # 2026-01-01 00:00:00 UTC. A clock before this is not set.
    FIRST_VALID = 1767225600

    # setter: a Proc that takes epoch seconds and sets the clock, for a test.
    #   The default is Machine.set_hwclock.
    def initialize(first_valid: FIRST_VALID, setter: nil)
      @first_valid = first_valid
      @setter = setter
    end

    # Epoch seconds
    def now
      Time.now.to_i
    end

    # Seconds after the reset. Use this for an interval: it does not jump.
    def uptime
      Machine.uptime_us / 1_000_000
    end

    def valid?
      @first_valid < now
    end

    # Set the clock from the source. Return true if the clock is set.
    def sync(source)
      time = source.fetch
      return false unless time.is_a?(Integer) && @first_valid < time
      set(time)
      true
    rescue => e
      puts "Cannot get the time: #{e.message}"
      false
    end

    private

    def set(time)
      setter = @setter
      setter ? setter.call(time) : Machine.set_hwclock(time)
    end
  end
end
