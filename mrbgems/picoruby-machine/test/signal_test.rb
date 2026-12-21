class SignalTest < Picotest::Test
  # Kernel#trap sets the same handler as Signal.trap and returns the old one
  def test_kernel_trap
    handler = Proc.new { }
    old = trap(:CONT, handler)
    assert_equal handler.object_id, Signal.trap(:CONT, old).object_id
    old = trap("CONT") { }
    assert_true Signal.trap(:CONT, old).is_a?(Proc)
  end

  # IRB's forms (irb.rb): a name with "SIG" is the same signal, as in CRuby
  def test_trap_a_name_with_sig
    handler = Proc.new { }
    old = trap("SIGCONT", handler)
    assert_equal handler.object_id, trap(:CONT, old).object_id
    old = trap(:SIGCONT, handler)
    assert_equal handler.object_id, trap("CONT", old).object_id
  end

  # On POSIX the process catches SIGINT while a Proc is trapped for it, and
  # keeps catching it for "DEFAULT" (Interrupt is Ruby's default); it lets
  # the signal go for "SYSTEM_DEFAULT". With nothing caught, dispatching
  # runs no handler.
  def test_sigint_is_caught_while_a_proc_is_trapped
    skip "only the mruby VM catches SIGINT for a trap" if femtoruby?
    called = false
    old = Signal.trap(:INT) { called = true }
    begin
      assert_true Machine.__trap_sigint(true)
      assert_false Machine.__sigint_pending?
      Signal.__dispatch_pending
      assert_false called
    ensure
      Signal.trap(:INT, old || "DEFAULT")
    end
    Signal.trap(:INT, "DEFAULT")
    assert_true Machine.__trap_sigint(true)
    Signal.trap(:INT, "SYSTEM_DEFAULT")
    assert_false Machine.__trap_sigint(false)
    Signal.trap(:INT, "DEFAULT")
  end

  # The commands CRuby's trap takes are taken, and returned as the old
  # handler; another raises ArgumentError
  def test_trap_commands
    old = Signal.trap(:INT, "IGNORE")
    begin
      assert_equal "IGNORE", Signal.trap(:INT, "SIG_IGN")
      assert_equal "SIG_IGN", Signal.trap(:INT, nil)
      assert_nil Signal.trap(:INT, "SYSTEM_DEFAULT")
      assert_equal "SYSTEM_DEFAULT", Signal.trap(:INT, "EXIT")
      assert_equal "EXIT", Signal.trap(:INT, "SIG_DFL")
      assert_raise(ArgumentError) { Signal.trap(:INT, "NOSUCH") }
      assert_equal "SIG_DFL", Signal.trap(:INT, "DEFAULT")
    ensure
      Signal.trap(:INT, old || "DEFAULT")
    end
  end

  # trap(:INT) and the dispatch work on every build without respond_to?
  # (mruby/c has it only from picoruby-metaprog); with nothing caught the
  # handler does not run
  def test_trap_int_and_dispatch_on_every_build
    called = false
    old = Signal.trap(:INT) { called = true }
    begin
      Signal.__dispatch_pending
      assert_false called
    ensure
      Signal.trap(:INT, old || "DEFAULT")
    end
  end

  # A signal only the host lists can be trapped, and gets its handler back;
  # one nobody knows raises ArgumentError
  def test_trap_a_signal_only_the_host_lists
    names = Signal.list.keys
    host_only = nil
    i = 0
    while i < names.size
      host_only ||= names[i] if Signal::LIST[names[i]].nil?
      i += 1
    end
    if host_only
      handler = Proc.new { }
      old = Signal.trap(host_only, handler)
      assert_equal handler.object_id, Signal.trap(host_only, old).object_id
    end
    assert_raise(ArgumentError) { Signal.trap("NOSUCHSIGNAL") { } }
  end

  # SIGINT to this process: the parent of the shell popen starts
  def interrupt_self
    IO.popen("kill -INT $PPID").read
  end

  # true where a trap(:INT) Proc gets this process's SIGINT: not on mruby/c,
  # on wasm (which has no kill), nor where the process was started with
  # SIGINT ignored
  def catches_sigint?
    return false if femtoruby? || wasm?
    old = Signal.trap(:INT) { }
    caught = Machine.__trap_sigint(true)
    Signal.trap(:INT, old || "DEFAULT")
    caught
  end

  # With no trap, a SIGINT raises Interrupt where the main program is, as
  # CRuby raises it in the main thread
  def test_untrapped_sigint_raises_interrupt_in_the_main_program
    skip "this process does not catch SIGINT" unless catches_sigint?
    Signal.trap(:INT, "DEFAULT")
    raised = false
    begin
      interrupt_self
      sleep 2
    rescue Interrupt
      raised = true
    end
    assert_true raised
  end

  # A fresh process catches SIGINT from the start: Interrupt with no trap,
  # exit for "EXIT"
  def test_a_process_takes_sigint_for_ruby_from_the_start
    skip "this process does not catch SIGINT" unless catches_sigint?
    out = run_script(%q(begin; IO.popen("kill -INT $PPID").read; sleep 2; puts "slept"; rescue Interrupt => e; puts "Interrupt #{e.message.inspect}"; end))
    assert_equal %q(Interrupt ""), out
    out = run_script(%q(trap(:INT, "EXIT"); IO.popen("kill -INT $PPID").read; sleep 2; puts "slept"))
    assert_equal "", out
  end

  # trap("INT", "IGNORE") has the process ignore the signal
  def test_ignored_sigint_is_ignored
    skip "this process does not catch SIGINT" unless catches_sigint?
    old = Signal.trap(:INT, "IGNORE")
    begin
      interrupt_self
      sleep 0.1
    ensure
      assert_equal "IGNORE", Signal.trap(:INT, old || "DEFAULT")
    end
  end

  def test_trapped_sigint_runs_during_sleep
    skip "this process does not catch SIGINT" unless catches_sigint?
    count = 0
    old = Signal.trap(:INT) { count += 1 }
    begin
      interrupt_self
      sleep 0.1
      assert_equal 1, count
      interrupt_self
      sleep 0.1
      assert_equal 2, count
    ensure
      Signal.trap(:INT, old || "DEFAULT")
    end
  end

  def test_trapped_sigint_runs_during_a_busy_loop
    skip "this process does not catch SIGINT" unless catches_sigint?
    called = false
    old = Signal.trap(:INT) { called = true }
    begin
      interrupt_self
      start = Machine.uptime_us
      while !called && Machine.uptime_us - start < 2_000_000
      end
      assert_true called
    ensure
      Signal.trap(:INT, old || "DEFAULT")
    end
  end

  # What the handler raises is raised in the main program, where it is
  def test_exception_from_a_sigint_handler_reaches_the_main_program
    skip "this process does not catch SIGINT" unless catches_sigint?
    old = Signal.trap(:INT) { raise ArgumentError, "from the handler" }
    message = nil
    unwound = false
    begin
      begin
        interrupt_self
        sleep 2
      ensure
        unwound = true
      end
    rescue ArgumentError => e
      message = e.message
    ensure
      Signal.trap(:INT, old || "DEFAULT")
    end
    assert_equal "from the handler", message
    assert_true unwound
  end

  # The main program waits while the handler runs, as CRuby's main thread
  # runs it: nothing of the main program comes between :h1 and :h2
  def test_main_program_waits_while_the_handler_runs
    skip "this process does not catch SIGINT" unless catches_sigint?
    log = []
    old = Signal.trap(:INT) { log << :h1; sleep 0.05; log << :h2 }
    begin
      interrupt_self
      start = Machine.uptime_us
      while !log.include?(:h2) && Machine.uptime_us - start < 2_000_000
        log << :m
        sleep 0.01
      end
    ensure
      Signal.trap(:INT, old || "DEFAULT")
    end
    i = log.index(:h1)
    assert_not_nil i
    assert_equal :h2, log[i.to_i + 1]
  end
end
