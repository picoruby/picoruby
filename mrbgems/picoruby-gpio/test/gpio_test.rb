class GpioTest < Picotest::Test
  def setup
  end

  def test_initialize_with_out
    gpio = GPIO.new(1, GPIO::OUT)
    assert_equal(GPIO, gpio.class)
  end

  def test_initialize_with_in_pull_up
    gpio = GPIO.new(2, GPIO::IN | GPIO::PULL_UP)
    assert_equal(GPIO::PULL_UP, gpio.instance_variable_get(:@pull))
  end

  def test_initialize_with_exclusive_flags
    assert_raise(ArgumentError) do
      GPIO.new(3, GPIO::IN | GPIO::OUT)
    end
    assert_raise(ArgumentError) do
      GPIO.new(4, GPIO::PULL_UP | GPIO::PULL_DOWN)
    end
  end

  def test_initialize_with_pin_out_of_range
    assert_raise(ArgumentError) do
      GPIO.new(256, GPIO::OUT)
    end
    assert_raise(ArgumentError) do
      GPIO.new(-1, GPIO::OUT)
    end
  end

  def test_class_methods_with_pin_out_of_range
    assert_raise(ArgumentError) do
      GPIO.set_dir_at(300, GPIO::OUT)
    end
    assert_raise(ArgumentError) do
      GPIO.read_at(-1)
    end
    assert_raise(ArgumentError) do
      GPIO.write_at(256, 1)
    end
    assert_raise(ArgumentError) do
      GPIO.high_at?(256)
    end
    assert_raise(ArgumentError) do
      GPIO.low_at?(-1)
    end
  end

  def test_instance_methods_with_pin_out_of_range
    gpio = GPIO.new(5, GPIO::OUT)
    gpio.instance_variable_set(:@pin, 300)
    assert_raise(ArgumentError) do
      gpio.read
    end
    assert_raise(ArgumentError) do
      gpio.write(1)
    end
    assert_raise(ArgumentError) do
      gpio.high?
    end
    assert_raise(ArgumentError) do
      gpio.low?
    end
  end

  def test_setmode
    gpio = GPIO.new(5, GPIO::IN)
    assert_equal(GPIO::IN, gpio.instance_variable_get(:@dir))
    gpio.setmode(GPIO::OUT)
    assert_equal(GPIO::OUT, gpio.instance_variable_get(:@dir))
  end

end
