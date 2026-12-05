# IO#wait_readable and IO#wait_writable (CRuby's io/wait) while mruby-io has
# none, for the IO build. A wait is a loop of IO.select probes with no
# timeout and sleep_ms between them, for two reasons: a timed select is cut
# short by the VM's tick signal and then answers an empty [[], [], []], and
# a select that blocks in C holds every task; sleep_ms lets the others run.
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
        start = Task.tick
        ios = [self]
        none = [] #: Array[IO]
        while true
          # steep cannot solve the X & io of IO.select's overloads for an Array[IO]
          ready = readable ? IO.select(ios, none, none, 0) : IO.select(none, ios, none, 0) # steep:ignore UnresolvedOverloading
          return self if ready && !ready[readable ? 0 : 1].empty?
          return nil if limit && Task.tick - start >= limit
          sleep_ms 10
        end
      end
    end
  end
end
