# IO.select that holds only the task that waits, for every IO of the IO
# build. mruby-io's waits in select(2), which holds every task, and the
# VM's tick signal cuts a timed select(2) short with empty arrays.
#
# A timeout of 0 (or below) is mruby-io's select as it is. Any other asks
# mruby-io's with 0 first; while nothing is ready, it waits as
# IO#wait_readable does (mrblib_io/io_wait.rb): in a task, on a
# Task::Queue that the table of socket_io.c wakes once one of the
# descriptors is ready; elsewhere (the root context, a block that C
# calls), with sleep_ms. Then it asks mruby-io's again. The answer is
# mruby-io's, so the read buffers count as ready as mruby-io has it.
class IO
  class << self
    # once only: loaded again, the alias would name the replacement
    alias __select_now select unless method_defined?(:__select_now)

    def select(readers, writers = nil, errors = nil, timeout = nil)
      if timeout && timeout <= 0
        return __select_now(readers, writers, errors, timeout)
      end
      limit = timeout ? (timeout * 1000).to_i : nil #: Integer?
      start = Task.tick
      while true
        ready = __select_probe(readers, writers, errors)
        return ready if ready
        left = limit ? limit - (Task.tick - start) : nil
        return nil if left && left <= 0
        __select_wait(readers, writers, left)
      end
    end

    # mruby-io's answer with a timeout of 0, or nil when nothing is ready
    def __select_probe(readers, writers, errors)
      ready = __select_now(readers, writers, errors, 0)
      return nil unless ready
      return nil if ready[0].empty? && ready[1].empty? && ready[2].empty?
      ready
    end

    # Waits until a descriptor may be ready, left ms at most (nil: no
    # limit). In a task, 100 ms at most too: the table cannot watch every
    # descriptor mruby-io's select can (the second one of a popen'd IO,
    # the errors), so those are probed again at least that often.
    def __select_wait(readers, writers, left)
      unless BasicSocket.__wait_parkable?
        sleep_ms(left && left < 10 ? left : 10)
        return
      end
      queue = Task::Queue.new
      begin
        readers&.each { |io| BasicSocket.__wait_add(io.fileno, false, queue) }
        writers&.each { |io| BasicSocket.__wait_add(io.fileno, true, queue) }
        queue.pop(timeout_ms: left && left < 100 ? left : 100)
      ensure
        BasicSocket.__wait_delete(queue)
      end
    end
  end
end
