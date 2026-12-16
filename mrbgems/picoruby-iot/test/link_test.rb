class IoTLinkTest < Picotest::Test
  def setup
    require "iot"
    @link = IoTFakeLink.new
    @clock = IoTFakeClock.new
    @downs = 0
    @heartbeat = IoT::Heartbeat.new
    @keeper = IoT::LinkKeeper.new(@link, @clock, heartbeat: @heartbeat) { @downs += 1 }
  end

  def test_interface
    link = IoT::Link.new
    assert_equal("link", link.name)
    assert_equal(60, link.time_limit)
    assert_raise(NotImplementedError) { link.connected? }
    assert_raise(NotImplementedError) { link.connect }
  end

  def test_connected
    @link.up = true
    assert(@keeper.keep)
    assert_equal(0, @link.attempts)
  end

  def test_connect_at_start
    @link.result = true
    assert(@keeper.keep)
    assert_equal(1, @link.attempts)
    assert_equal(0, @downs)
  end

  def test_retry_with_backoff
    @link.result = false
    assert_false(@keeper.keep)
    @clock.uptime = 59
    assert_false(@keeper.keep)
    assert_equal(1, @link.attempts)
    @clock.uptime = 60
    assert_false(@keeper.keep)
    assert_equal(2, @link.attempts)
    @clock.uptime = 179
    @keeper.keep
    assert_equal(2, @link.attempts)
    @clock.uptime = 180
    @link.result = true
    assert(@keeper.keep)
    assert_equal(3, @link.attempts)
  end

  def test_count_a_loss_one_time
    @link.up = true
    @keeper.keep
    @link.up = false
    @link.result = false
    @keeper.keep
    @clock.uptime = 1000
    @keeper.keep
    assert_equal(1, @downs)
  end

  def test_backoff_starts_again_after_a_connection
    @link.result = false
    @keeper.keep
    @clock.uptime = 60
    @link.result = true
    @keeper.keep
    @link.up = false
    @link.result = false
    @keeper.keep
    assert_equal(3, @link.attempts)
    @clock.uptime = 119
    @keeper.keep
    assert_equal(3, @link.attempts)
  end

  def test_heartbeat_while_connect
    @link.result = false
    during = nil
    @link.on_connect = Proc.new do
      # The limit during connect is time_limit + 120
      during = [@heartbeat.alive?(220), @heartbeat.alive?(221)]
      @clock.uptime = 50
    end
    @keeper.keep
    assert_equal([true, false], during)
    # The usual limit after connect
    assert(@heartbeat.alive?(170))
    assert_false(@heartbeat.alive?(171))
  end

  def test_error_in_connect
    @link.error = true
    assert_false(@keeper.keep)
    assert_equal(1, @link.attempts)
  end

  def test_clock_sync
    times = []
    clock = IoT::Clock.new(setter: Proc.new { |time| times << time })
    assert(clock.sync(IoTFakeSource.new(1797174305)))
    assert_equal([1797174305], times)
    assert_false(clock.sync(IoTFakeSource.new(100)))
    assert_false(clock.sync(IoTFakeSource.new(nil)))
    assert_false(clock.sync(IoTFakeSource.new(:error)))
    assert_equal([1797174305], times)
  end

  def test_clock_valid
    assert(IoT::Clock.new(first_valid: 0).valid?)
    assert_false(IoT::Clock.new(first_valid: 2**40).valid?)
  end

  def test_memory
    free_block = IoT::Memory.new.free_block
    assert(free_block.nil? || free_block.is_a?(Integer))
  end
end

class IoTFakeLink
  attr_accessor :up, :result, :error, :on_connect
  attr_reader :attempts

  def initialize
    @up = false
    @result = false
    @error = false
    @attempts = 0
  end

  def name
    "fake"
  end

  def connected?
    @up
  end

  def time_limit
    100
  end

  def connect
    @attempts += 1
    on_connect = @on_connect
    on_connect.call if on_connect
    raise "broken" if @error
    @up = @result
  end
end

class IoTFakeClock
  attr_accessor :uptime

  def initialize
    @uptime = 0
  end
end

class IoTFakeSource
  def initialize(time)
    @time = time
  end

  def fetch
    raise "no answer" if @time == :error
    @time
  end
end
