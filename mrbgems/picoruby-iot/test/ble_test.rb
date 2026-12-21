class IoTBleTest < Picotest::Test
  def setup
    require "iot"
  end

  def test_stubs_raise
    link = IoT::BleLink.new
    assert_equal("BLE", link.name)
    assert_raise(AbstractMethodError) { link.connected? }
    assert_raise(AbstractMethodError) { link.connect }
    assert_raise(AbstractMethodError) { IoT::GatewayTime.new.fetch }
    assert_raise(AbstractMethodError) { IoT::BleTransport.new.deliver({ "key" => "k" }) }
  end

  def test_stubs_have_the_interfaces
    assert(IoT::BleLink.new.is_a?(IoT::Link))
    assert(IoT::GatewayTime.new.is_a?(IoT::TimeSource))
    assert(IoT::BleTransport.new.is_a?(IoT::Transport))
  end

  def test_message_names_the_class
    message = nil
    begin
      IoT::BleLink.new.connect
    rescue AbstractMethodError => e
      message = e.message
    end
    assert_equal("IoT::BleLink#connect is not implemented", message)
  end

  # An application that uses a stub must stop, not retry
  def test_rescue_does_not_catch_the_stub
    caught = false
    begin
      begin
        IoT::BleLink.new.connect
      rescue => e
        caught = true
      end
    rescue AbstractMethodError
    end
    assert_false(caught)
    assert_false(AbstractMethodError.new.is_a?(StandardError))
  end
end
