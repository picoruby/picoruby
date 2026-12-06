# IO#wait_readable and IO#wait_writable (CRuby's io/wait) while mruby-io has
# none, for the IO build.
#
# A task puts its descriptor in the table of socket_io.c and pops a
# Task::Queue; the scheduler service there polls the table and pushes once
# the descriptor is ready. The wait holds only the task, and it ends at most
# one tick after the descriptor is ready.
#
# Where a task cannot pop a queue (the root context, a block that C calls),
# the wait is a loop of IO.select probes with no timeout and sleep_ms
# between them, for two reasons: a timed select is cut short by the VM's
# tick signal and then answers an empty [[], [], []], and a select that
# blocks in C holds every task; sleep_ms lets the others run.
if Object.const_defined?(:IO) && BasicSocket.ancestors.include?(IO)
  class IO
    unless method_defined?(:wait_readable)
      # self once readable; nil when timeout seconds passed first (nil
      # timeout: wait until readable)
      def wait_readable(timeout = nil)
        __wait_ready(timeout, true)
      end
    end

    unless method_defined?(:wait_writable)
      def wait_writable(timeout = nil)
        __wait_ready(timeout, false)
      end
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
end
