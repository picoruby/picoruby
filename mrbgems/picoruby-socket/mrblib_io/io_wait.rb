# IO#wait_readable and IO#wait_writable (CRuby's io/wait) for the IO build.
# They replace mruby-io's, which ask IO.select again after the wait: when
# another task closed the stream meanwhile, that raises IOError in the task
# that waits. These answer self, and the read that follows finds the stream
# closed.
#
# A task puts its descriptor in the table of socket_io.c and pops a
# Task::Queue; the scheduler service there polls the table and pushes once
# the descriptor is ready. The wait holds only the task, and it ends at most
# one tick after the descriptor is ready.
#
# Where a task cannot pop a queue (the root context, a block that C calls),
# the wait is a loop of IO.select probes with no timeout and sleep_ms
# between them: a select that blocks in C holds every task, and sleep_ms
# lets the others run.
class IO
  # self once readable; nil when timeout seconds passed first (nil
  # timeout: wait until readable)
  def wait_readable(timeout = nil)
    __wait_ready(timeout, true)
  end

  def wait_writable(timeout = nil)
    __wait_ready(timeout, false)
  end

  unless method_defined?(:__wait_ready)
    private def __wait_ready(timeout, readable)
      limit = timeout ? (timeout * 1000).to_i : nil #: Integer?
      return self if __wait_probe(readable)
      return nil if limit && limit <= 0
      if BasicSocket.__wait_parkable?
        queue = Task::Queue.new
        BasicSocket.__wait_add(fileno, !readable, queue)
        begin
          woke = limit ? queue.pop(timeout_ms: limit) : queue.pop
        ensure
          BasicSocket.__wait_delete(queue)
        end
        return woke ? self : nil
      end
      start = Task.tick
      while true
        sleep_ms 10
        return self if __wait_probe(readable)
        return nil if limit && Task.tick - start >= limit
      end
    end
  end

  unless method_defined?(:__wait_probe)
    # whether the descriptor is ready now, without waiting
    private def __wait_probe(readable)
      ios = [self]
      none = [] #: Array[IO]
      # steep cannot solve the X & io of IO.select's overloads for an Array[IO]
      ready = readable ? IO.select(ios, none, none, 0) : IO.select(none, ios, none, 0) # steep:ignore UnresolvedOverloading
      ready ? !ready[readable ? 0 : 1].empty? : false
    end
  end
end
