class IoTBasicTest < Picotest::Test
  def setup
    require "iot"
  end

  def test_version
    assert_equal(1, IoT::VERSION)
  end

  def test_backoff_doubles_up_to_max
    backoff = IoT::Backoff.new
    assert(backoff.ready?(0))
    now = 1000
    [60, 120, 240, 480, 600, 600].each do |wait|
      backoff.fail(now)
      assert_false(backoff.ready?(now + wait - 1))
      assert(backoff.ready?(now + wait))
      now += wait
    end
  end

  def test_backoff_reset
    backoff = IoT::Backoff.new(first: 5, max: 20)
    backoff.fail(0)
    backoff.fail(5)
    assert_false(backoff.ready?(14))
    backoff.reset
    assert(backoff.ready?(0))
    backoff.fail(100)
    assert_false(backoff.ready?(104))
    assert(backoff.ready?(105))
  end

  def test_heartbeat_without_task
    assert(IoT::Heartbeat.new.alive?(1000))
  end

  def test_heartbeat_deadline
    heartbeat = IoT::Heartbeat.new
    heartbeat.beat("main", 100, 120)
    assert(heartbeat.alive?(220))
    assert_false(heartbeat.alive?(221))
    heartbeat.beat("main", 221, 120)
    assert(heartbeat.alive?(341))
  end

  def test_heartbeat_limit_of_each_task
    heartbeat = IoT::Heartbeat.new
    heartbeat.beat("main", 100, 120)
    heartbeat.beat("sensor", 100, 30)
    assert_nil(heartbeat.stalled(130))
    assert_equal("sensor", heartbeat.stalled(131))
  end

  def test_health_round_trip
    health = IoT::Health.new
    health.reboots = 2
    health.link_down = 1
    health.add_free_block(5000)
    health.add_free_block(7000)
    health.add_free_block(4000)
    saved = JSON.parse(JSON.generate(health.to_h))
    assert_equal(health.to_h, IoT::Health.new(saved).to_h)
    assert_equal(4000, IoT::Health.new(saved).free_block)
  end

  def test_health_from_nothing
    health = IoT::Health.new(nil)
    assert_equal(0, health.reboots)
    assert_equal(0, health.link_down)
    assert_equal(0, health.send_errors)
    assert_equal(0, health.errors)
    assert_nil(health.free_block)
  end

  def test_health_ignores_other_keys
    health = IoT::Health.new({ "reboots" => 3, "date" => "2026-12-14" })
    assert_equal(3, health.reboots)
    assert_equal(IoT::Health::KEYS, health.to_h.keys)
  end
end
