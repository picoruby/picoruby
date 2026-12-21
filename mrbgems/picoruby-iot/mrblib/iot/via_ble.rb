module IoT
  # A link over BLE to a gateway, such as a phone or a small computer. The
  # gateway sends the messages to the receiver and gives the time. The
  # device cannot reach the internet without the gateway.
  #
  # These classes are stubs. They do not give the abstract methods of their
  # base classes, so a call raises AbstractMethodError, and an application
  # that uses a stub stops at once. The protocol between the device and the
  # gateway is not decided yet. The gateway must use the key of an entry to
  # find a message that it received two times.
  #
  # A real link will need picoruby-ble in the build config.
  class BleLink < Link
    def name
      "BLE"
    end
  end

  # The time that the gateway gives
  class GatewayTime < TimeSource
  end

  # Gives an entry of the Outbox to the gateway
  class BleTransport < Transport
  end
end
