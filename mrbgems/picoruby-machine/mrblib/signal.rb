class SignalException < Exception
end

class Interrupt < SignalException
end

module Signal
  HANDLERS = {
    0 => "DEFAULT",
    2 => "DEFAULT",
    18 => "DEFAULT",
    20 => "DEFAULT",
  }
  LIST = {
    "EXIT" => 0,
    "INT" => 2,
    "CONT" => 18,
    "TSTP" => 20,
  }
  # What the task of a caught SIGINT runs. Made here, not in trap: a task
  # needs a Proc of Ruby code, and picoruby-aot compiles the blocks of a
  # method to C.
  SIGINT_RUNNER = RUBY_ENGINE == "mruby" ? Proc.new { Signal.__run_sigint } : nil

  def self.trap(signal, command = nil, &block)
    # @type var signal: Signal::signal_t
    # @type var command: Signal::handler_t
    num = __trap_key(signal)
    old_handler = HANDLERS[num]
    handler = command || block
    mode = __sigint_mode(handler)
    Kernel.raise ArgumentError.new("wrong trap - #{handler}") if mode.nil?
    HANDLERS[num] = handler
    # A POSIX process with no SIGINT handler of its own (the picoruby
    # command) catches the signal from the start (the end of this file):
    # for the Proc trapped, run in a task of its own as soon as the running
    # one is switched out, and with none for Interrupt, as CRuby's default.
    # "IGNORE" has the signal ignored and "SYSTEM_DEFAULT" leaves it to the
    # OS. On the mruby VM the method always exists and answers false where
    # nothing is caught (r2p2). mruby/c catches nothing, and its Machine
    # has no C methods before `require "machine"`, so it is not asked there.
    if num == 2 && RUBY_ENGINE == "mruby"
      Machine.__trap_sigint(mode, SIGINT_RUNNER)
    end
    old_handler
  end

  # How the process is to take SIGINT for handler, as CRuby's trap has
  # the commands: caught (true) for a Proc, "DEFAULT" and "EXIT"; ignored
  # (:ignore) for "IGNORE", nil and ""; the OS's own (false) for
  # "SYSTEM_DEFAULT"; nil for a command CRuby does not have
  def self.__sigint_mode(handler)
    case handler
    when nil, "", "IGNORE", "SIG_IGN"
      :ignore
    when "SYSTEM_DEFAULT"
      false
    when "DEFAULT", "SIG_DFL", "EXIT"
      true
    else
      handler.is_a?(Proc) ? true : nil
    end
  end

  # What a SIGINT the process caught does: the trapped Proc runs, "EXIT"
  # exits, and with neither Interrupt is raised where the main program is,
  # as CRuby raises it in the main thread. An ignored signal never gets
  # here: trap had the process ignore it.
  def self.__deliver_sigint
    handler = HANDLERS[2]
    if handler.is_a?(Proc)
      handler.call
    elsif handler == "EXIT"
      Kernel.exit
    else
      Kernel.raise Interrupt.new("")
    end
  end

  # The task of a caught SIGINT. In CRuby the handler runs in the main
  # thread, so the main task is suspended while it runs (its sleep or wait
  # goes on after), and what the handler raises (exit's SystemExit too) is
  # raised where the main task is. A main task suspended already, by a job
  # control of the program, is left as it is.
  def self.__run_sigint
    main = Task.get("main")
    held = main if main && main.status != "SUSPENDED"
    held&.suspend
    begin
      __deliver_sigint
    rescue Exception => e
      # nil from a main task that has ended
      Kernel.raise e unless main&.raise(e)
    ensure
      # a raise woke it already: then this does nothing
      held&.resume
    end
  end

  # Deliver a SIGINT the process caught since the last call, as CRuby
  # would have when it arrived. A waiting loop calls this between waits,
  # where running Ruby code is safe, for a wait that does not let other
  # tasks run.
  def self.__dispatch_pending
    # RUBY_ENGINE, not respond_to?: see trap
    if RUBY_ENGINE == "mruby" && Machine.__sigint_pending?
      __deliver_sigint
    end
  end

  def self.list
    LIST
  end

  # Run the handler trapped for signal, if a Proc: the shell delivers the
  # Ctrl-C and Ctrl-Z of its terminal this way, and takes the default
  # action itself (stopping the program). A SIGINT the process caught goes
  # through __deliver_sigint instead, with Interrupt as its default.
  def self.raise(signal)
    handler = HANDLERS[signum(signal)]
    if handler.is_a?(Proc)
      handler.call
    else
      case handler
      when nil, "", "IGNORE", "SIG_IGN", "DEFAULT", "SIG_DFL", "SYSTEM_DEFAULT"
        return
      when "EXIT"
        Kernel.exit
      else
        # Kernel's: a bare raise here is this method
        Kernel.raise RuntimeError.new("Unknown signal handler: #{handler}")
      end
    end
  end

  private

  def self.signum(signal)
    num = case signal
          when Integer
            if LIST.values.any? { |v| v == signal }
              signal
            else
              nil
            end
          when String, Symbol
            LIST[__signame(signal)]
          end
    if num.nil?
      # Kernel's: a bare raise here is Signal.raise, which calls signum
      Kernel.raise ArgumentError.new("Unknown signal: #{signal}")
    end
    # @type var num: Integer
    num
  end

  # Where trap keeps the handler for signal: under its number for a signal
  # this module delivers, and for one only the host lists (Signal.list from
  # mruby-signal, as INFO) under its name or host number, apart from those,
  # as for a process that never receives it.
  def self.__trap_key(signal)
    host = list
    unless host == LIST
      case signal
      when String, Symbol
        name = __signame(signal)
        return name if LIST[name].nil? && host[name]
      when Integer
        return signal if !LIST.values.include?(signal) && host.values.include?(signal)
      end
    end
    signum(signal)
  end

  # The name of signal without "SIG": CRuby takes trap("SIGINT") and
  # trap(:SIGINT) as trap("INT"), and Signal.list has the bare names
  def self.__signame(signal)
    name = signal.to_s
    return name unless name.start_with?("SIG")
    name[3, name.length - 3] || name
  end

end

module Kernel
  # trap(signal, command = nil) { } is Signal.trap, as in CRuby
  def trap(signal, command = nil, &block)
    Signal.trap(signal, command, &block) # steep:ignore UnresolvedOverloading
  end
end

# A SIGINT with no trap raises Interrupt in the main program, as CRuby's
# does: a POSIX process with no SIGINT handler of its own (the picoruby
# command) catches the signal from the start. One started with the signal
# ignored keeps that, as in CRuby, and r2p2's shell takes the Ctrl-C of
# its terminal itself (Machine.poll_signal).
Machine.__trap_sigint(true, Signal::SIGINT_RUNNER) if RUBY_ENGINE == "mruby"
