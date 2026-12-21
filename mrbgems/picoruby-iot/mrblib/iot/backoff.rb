module IoT
  # The wait between two retries. It starts at first and doubles up to max.
  # The unit is seconds, on any clock.
  class Backoff
    def initialize(first: 60, max: 600)
      @first = first
      @max = max
      reset
    end

    def reset
      @wait = @first
      @retry_at = nil
    end

    def ready?(now)
      retry_at = @retry_at
      retry_at.nil? || retry_at <= now
    end

    # now: the time when the failure is known
    def fail(now)
      @retry_at = now + @wait
      @wait *= 2
      @wait = @max if @max < @wait
    end
  end
end
