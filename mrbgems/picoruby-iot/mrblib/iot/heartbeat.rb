module IoT
  # Knows if each task makes progress. Use seconds of uptime for now, because
  # the wall clock can jump.
  class Heartbeat
    def initialize
      @deadlines = {}
    end

    # The task must call beat again in limit seconds
    def beat(name, now, limit)
      @deadlines[name] = now + limit
    end

    # A task that did not call beat yet does not count
    def alive?(now)
      stalled(now).nil?
    end

    # Return the name of a task that makes no progress, or nil
    def stalled(now)
      names = @deadlines.keys
      i = 0
      while i < names.size
        name = names[i]
        return name if @deadlines[name] < now
        i += 1
      end
      nil
    end
  end
end
