class IoTLocalTimeTest < Picotest::Test
  EPOCH = 1797174305 # 2026-12-14 00:05:05 +09:00

  def setup
    require "iot"
  end

  def test_local_time
    local = IoT::LocalTime.parse("+09:00")
    assert_equal(32400, local.offset)
    assert_equal("2026-12-14", local.date(EPOCH))
    assert_equal("2026-12-13", local.date(EPOCH - 306))
    assert_equal("0:05", local.clock(EPOCH))
    assert_equal(0, local.hour(EPOCH))
    assert_equal(305, local.second_of_day(EPOCH))
    assert_equal(EPOCH - 305, local.midnight(EPOCH))
  end

  def test_negative_offset
    local = IoT::LocalTime.parse("-03:30")
    assert_equal(-12600, local.offset)
    assert_equal("2026-12-13", local.date(EPOCH))
    assert_equal("11:35", local.clock(EPOCH))
  end

  def test_parse_time
    assert_equal(0, IoT::LocalTime.parse_time("00:00"))
    assert_equal(34200, IoT::LocalTime.parse_time("09:30"))
    assert_equal(86340, IoT::LocalTime.parse_time("23:59"))
  end

  def test_invalid_time
    # 32400 is the value that some YAML parsers give for an unquoted 09:00
    [32400, nil, "9:00", "24:00", "09:60", "ab:cd", "09:00:00"].each do |value|
      assert_nil(IoT::LocalTime.parse_time(value))
    end
  end

  def test_invalid_offset
    [nil, 540, "09:00", "Asia/Tokyo", "+9:00", "+09:60", "*09:00"].each do |value|
      assert_nil(IoT::LocalTime.parse_offset(value))
    end
    assert_raise(ArgumentError) { IoT::LocalTime.parse("Asia/Tokyo") }
  end
end
