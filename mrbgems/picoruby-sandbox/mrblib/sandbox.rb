require 'metaprog' if RUBY_ENGINE == 'mruby/c'

class Sandbox

  TIMEOUT = 10_000 # 10 sec

  # The task state :SUSPENDED has two sources:
  # - Sandbox#suspend. This is job control (Ctrl-Z and fg in the shell).
  #   Nobody is going to resume the task on its own, so wait returns.
  # - The task suspends itself to wait for an event: JS::Promise#await on
  #   wasm (issue #545), or Task#suspend with a resume from another task.
  #   The event resumes the task, so wait keeps waiting, as it does for
  #   sleep, and resume from outside must not run the task before the
  #   event (the resume from the event would then hit a later suspend of
  #   the same task).
  # @suspended records that suspend was called. wait clears it on entry:
  # a suspend from an earlier wait (irb suspends the sandbox between
  # lines) must not end the next one.
  # @suspended_task records that suspend changed the task state, so
  # resume undoes only that.
  # @suspend_pending records a suspend that found the task suspended by
  # itself. The event resumes the task, and the shell then calls
  # poll_pending_suspend while it waits for input: the first poll that
  # finds the task running (or sleeping) suspends it. The task runs
  # until that poll, one or two timeslices, and a poll runs only while
  # the shell is at the prompt. A stop flag in mruby-task would settle
  # this in C: resume would leave a stopped task suspended and record
  # the resume, and the continue would apply it, as SIGSTOP and SIGCONT
  # do for a process blocked in read(2). That change is pending for the
  # long-term design of mruby-task.
  def suspend
    @suspended = true
    if state == :SUSPENDED
      @suspend_pending = true
    else
      suspend_task
      @suspended_task = true
    end
    nil
  end

  # Returns true when it suspended the task.
  def poll_pending_suspend
    return false unless @suspend_pending
    case state
    when :SUSPENDED
      return false
    when :DORMANT
      # The task finished before any poll. Nothing to suspend.
      @suspend_pending = false
      return false
    end
    @suspend_pending = false
    suspend_task
    @suspended_task = true
    true
  end

  def resume
    # A resume (fg) before the event: the task waits for the event as it
    # did before the suspend, and the caller's wait follows it.
    @suspend_pending = false
    return false unless @suspended_task
    @suspended_task = false
    resume_task
  end

  def wait(timeout: TIMEOUT)
    @suspended = false
    sleep_ms 5
    signal_self_manage = Machine.pop_signal_self_manage
    loop(timeout, signal_self_manage)
  end

  # inline: true runs the file on the calling task (Sandbox#run_inline,
  # mruby VM only) and returns its value; an exception in the file reaches
  # the caller. Otherwise the file runs on the sandbox task and, with
  # join: true, load_file waits for it.
  def load_file(path, join: true, inline: false)
    f = File.open(path, "r")
    begin
      # An empty file has nothing to run, like `require` of an empty file
      # in CRuby. Return without starting the task: an empty program never
      # reaches DORMANT on the mruby VM and wait would block forever. A
      # caller that needs content (an executable) checks the size itself.
      rb = f.read.to_s
      return nil if rb.empty?
      # exec_mrb keeps only a pointer into this string's data (it is not copied),
      # so retain it on the instance to keep it alive for the task's lifetime and
      # prevent GC from freeing the bytecode while the task is still running.
      @code = rb
      is_rite = rb.start_with?(RITE_VERSION)
      if inline
        if is_rite
          load_mrb(rb) or raise RuntimeError, "#{path}: failed to load bytecode"
        else
          if rb.start_with?("RITE") # not valid RITE version
            raise RuntimeError, "#{path}: invalid RITE version: #{rb.byteslice(0, 8)}"
          end
          unless compile(rb, filename: path)
            raise RuntimeError, "#{path}: compile failed"
          end
        end
        return run_inline
      end
      started = if is_rite
        exec_mrb(rb)
      else
        if rb.start_with?("RITE") # not valid RITE version
          raise RuntimeError, "#{path}: invalid RITE version: #{rb.byteslice(0, 8)}"
        end
        unless compile(rb, filename: path)
          raise RuntimeError, "#{path}: compile failed"
        end
        execute
      end
      # exec_mrb and execute return false when the VM rejects the bytecode.
      # Returning quietly here made a broken file look like a program that
      # ran and printed nothing.
      unless started
        raise RuntimeError, "#{path}: failed to load bytecode"
      end
      wait(timeout: nil) if join
    ensure
      f.close
    end
  end

  private

  def loop(timeout, signal_self_manage)
    n = 5
    while self.state != :DORMANT && !(@suspended && self.state == :SUSPENDED) do
      unless signal_self_manage
        # poll_signal reports the pending signal as a value (:INT / :TSTP / nil)
        # instead of raising Interrupt / SignalException, so Ctrl-C and Ctrl-Z
        # are handled with plain control flow rather than rescue clauses.
        case Machine.poll_signal
        when :INT
          begin
            Watchdog.disable
            puts "Watchdog disabled"
          rescue NameError
            # ignore. maybe POSIX
          rescue NotImplementedError
            # ignore. The watchdog cannot be stopped once started (nRF52)
          end
          puts "^C"
          Signal.raise(:INT)
          self.stop
          # stop does not unwind the task, so an INT handler the program
          # installed (and did not remove from inside the handler) would
          # otherwise outlive its frame and fire again on the next Ctrl-C.
          Signal.trap(:INT, "DEFAULT")
          return true # should be false?
        when :TSTP
          Signal.raise(:TSTP)
          return false
        end
      end
      sleep_ms 5
      if timeout
        n += 5
        if timeout < n
          puts "Error: Timeout (sandbox.state: #{self.state})"
          return false
        end
      end
    end
    return true
  end

end
