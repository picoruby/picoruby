module IoT
  # Runs the main loop of the application, and its other tasks:
  #
  #   runner = IoT::Runner.new(supervisor: IoT::Supervisor.new)
  #   runner.start
  #   runner.add_task("sensor", interval_ms: 200, limit: 30) { monitor.observe(sensor.high?) }
  #   runner.run(on_error: Proc.new { health.errors += 1 }) { app.cycle }
  #   puts "stopped"
  #
  # run returns after Ctrl-C on the USB console. The shell of R2P2 calls the
  # handler of :INT for Ctrl-C; a program that started at boot gets the signal
  # from Machine.poll_signal. Runner reads both.
  #
  # An error in the block of run does not stop the loop. After max_errors
  # errors with no success between them, run raises the last one: the main
  # task ends, and the Supervisor lets the watchdog reset the device.
  #
  # add_task and Supervisor need PicoRuby (the mruby VM). FemtoRuby (mruby/c)
  # cannot spawn a task from a block.
  class Runner
    MAIN = "main"

    attr_reader :clock, :heartbeat

    # limit: the main task must finish a cycle in this number of seconds
    # supervisor: a Supervisor, or nil for no watchdog
    def initialize(clock: nil, heartbeat: nil, limit: 120, interval_ms: 1000, max_errors: 60, supervisor: nil)
      @clock = clock || Clock.new
      @heartbeat = heartbeat || Heartbeat.new
      @limit = limit
      @interval_ms = interval_ms
      @max_errors = max_errors
      @supervisor = supervisor
      @running = false
      @previous_int = nil
    end

    def running?
      @running
    end

    # Start to watch. Call it before a long setup, such as the first
    # connection. run calls it if the application did not.
    def start
      return if @running
      @running = true
      runner = self
      @previous_int = Signal.trap(:INT) { runner.stop }
      beat
      supervisor = @supervisor
      supervisor.start(self) if supervisor
    end

    # Tell the tasks to end. run returns after the current cycle.
    def stop
      return unless @running
      @running = false
      Signal.trap(:INT, @previous_int || "DEFAULT")
    end

    # Tell the Heartbeat that the main task makes progress. Give a longer
    # limit before a long call.
    def beat(limit = @limit)
      @heartbeat.beat(MAIN, @clock.uptime, limit)
    end

    # Sleep for the interval. Stop after Ctrl-C.
    def wait
      sleep_ms @interval_ms
      stop if Machine.poll_signal == :INT
    end

    # Start a task that calls the block each interval_ms while the runner
    # runs. The task must call the block again in limit seconds. An error in
    # the block ends the task, and the Supervisor resets the device.
    def add_task(name, interval_ms:, limit:, &block)
      runner = self
      heartbeat = @heartbeat
      clock = @clock
      heartbeat.beat(name, clock.uptime, limit)
      Task.new(name: name) do
        while runner.running?
          block.call
          heartbeat.beat(name, clock.uptime, limit)
          sleep_ms interval_ms
        end
      end
    end

    # Call the block each interval until stop. on_error: a Proc that takes
    # the error, for a count or a log.
    def run(on_error: nil, &block)
      start
      errors = 0
      while @running
        beat
        begin
          block.call
          errors = 0
        rescue => e
          errors += 1
          puts "Error: #{e.class}: #{e.message}"
          on_error.call(e) if on_error
          raise e if @max_errors <= errors
        end
        wait if @running
      end
    end
  end

  # A task that enables the hardware watchdog while each task of the Runner
  # makes progress. If a task stops, the Supervisor does not enable the
  # watchdog again, and the watchdog resets the device. It needs
  # picoruby-watchdog in the build config.
  class Supervisor
    # Less than the maximum of RP2040 and RP2350 (8388 ms)
    WATCHDOG_MS = 8000

    # watchdog: an object with enable(ms) and disable, for a test. The
    #   default is Watchdog.
    def initialize(watchdog_ms: WATCHDOG_MS, interval_ms: 1000, watchdog: nil)
      @watchdog_ms = watchdog_ms
      @interval_ms = interval_ms
      @watchdog = watchdog
    end

    def start(runner)
      watchdog = @watchdog || Watchdog
      watchdog_ms = @watchdog_ms
      interval_ms = @interval_ms
      heartbeat = runner.heartbeat
      clock = runner.clock
      Task.new(name: "watchdog") do
        stalled = nil
        while runner.running? && stalled.nil?
          # Enable again each time, not feed: another program, such as
          # /bin/wifi_connect of R2P2, can disable the watchdog
          watchdog.enable(watchdog_ms)
          sleep_ms interval_ms
          stalled = heartbeat.stalled(clock.uptime)
        end
        if runner.running?
          puts "No progress: #{stalled}. The watchdog resets the device"
        else
          watchdog.disable
        end
      end
    end
  end

  # Shows an error on an LED, for a device without a display
  class Blinker
    # led: an object with write(0 or 1), such as GPIO or CYW43::GPIO
    def initialize(led, interval_ms: 100)
      @led = led
      @interval_ms = interval_ms
    end

    # Blink the number of times
    def blink(times)
      led = @led
      i = 0
      while i < times
        led.write(1)
        sleep_ms @interval_ms
        led.write(0)
        sleep_ms @interval_ms
        i += 1
      end
    end

    # Blink until Ctrl-C
    def blink_until_interrupt
      blink(1) until Machine.poll_signal == :INT
    end
  end
end
