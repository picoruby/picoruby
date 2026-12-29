class IoTRunnerTest < Picotest::Test
  def setup
    require "iot"
    @clock = IoTRunnerClock.new
  end

  def runner(max_errors: 60)
    IoT::Runner.new(clock: @clock, interval_ms: 1, max_errors: max_errors)
  end

  def test_run_until_stop
    r = runner
    count = 0
    r.run do
      count += 1
      r.stop if count == 3
    end
    assert_equal(3, count)
    assert_false(r.running?)
  end

  def test_run_beats_the_main_task
    r = runner
    r.run do
      @clock.uptime = 10
      r.stop
    end
    assert(r.heartbeat.alive?(120))
    assert_false(r.heartbeat.alive?(121))
  end

  def test_errors_do_not_stop_the_loop
    r = runner(max_errors: 3)
    count = 0
    errors = []
    r.run(on_error: Proc.new { |e| errors << e.message }) do
      count += 1
      r.stop if count == 5
      # Errors with a success between them
      raise "e#{count}" if count % 2 == 1
    end
    assert_equal(5, count)
    assert_equal(["e1", "e3", "e5"], errors)
  end

  def test_errors_in_a_row_end_the_loop
    r = runner(max_errors: 3)
    count = 0
    assert_raise(RuntimeError) do
      r.run do
        count += 1
        raise "broken"
      end
    end
    assert_equal(3, count)
    # The runner still runs, so the Supervisor does not disable the watchdog
    assert(r.running?)
    r.stop
  end

  def test_task_beats_while_it_runs
    skip "FemtoRuby cannot spawn a task from a block" if femtoruby?
    r = runner
    r.start
    calls = 0
    r.add_task("sensor", interval_ms: 1, limit: 30) { calls += 1 }
    sleep_ms 50
    r.stop
    sleep_ms 10
    assert(0 < calls)
    # The limit of the main task is 120, and the limit of the sensor is 30
    assert(r.heartbeat.alive?(30))
    assert_equal("sensor", r.heartbeat.stalled(31))
  end

  def test_supervisor_disables_the_watchdog_after_stop
    skip "FemtoRuby cannot spawn a task from a block" if femtoruby?
    watchdog = IoTFakeWatchdog.new
    r = IoT::Runner.new(clock: @clock, interval_ms: 1,
      supervisor: IoT::Supervisor.new(interval_ms: 1, watchdog: watchdog))
    r.start
    sleep_ms 20
    r.stop
    sleep_ms 20
    assert(0 < watchdog.enabled)
    assert_equal(8000, watchdog.ms)
    assert(watchdog.disabled)
  end

  def test_supervisor_lets_the_watchdog_reset
    skip "FemtoRuby cannot spawn a task from a block" if femtoruby?
    watchdog = IoTFakeWatchdog.new
    r = IoT::Runner.new(clock: @clock, interval_ms: 1,
      supervisor: IoT::Supervisor.new(interval_ms: 1, watchdog: watchdog))
    r.start
    sleep_ms 20
    # The main task makes no progress
    @clock.uptime = 1000
    sleep_ms 20
    enabled = watchdog.enabled
    sleep_ms 20
    assert_equal(enabled, watchdog.enabled)
    assert_false(watchdog.disabled)
    r.stop
  end

  def test_blinker
    led = IoTFakeLed.new
    IoT::Blinker.new(led, interval_ms: 1).blink(2)
    assert_equal([1, 0, 1, 0], led.values)
  end
end

# Each test file runs in its own process, so this file has its own fakes
class IoTRunnerClock
  attr_accessor :uptime

  def initialize
    @uptime = 0
  end
end

class IoTFakeWatchdog
  attr_reader :enabled, :ms, :disabled

  def initialize
    @enabled = 0
    @disabled = false
  end

  def enable(ms)
    @ms = ms
    @enabled += 1
  end

  def disable
    @disabled = true
  end
end

class IoTFakeLed
  attr_reader :values

  def initialize
    @values = []
  end

  def write(value)
    @values << value
  end
end
