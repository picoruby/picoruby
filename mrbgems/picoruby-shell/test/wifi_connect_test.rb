# shell_executables/wifi_connect.rb with a WiFi driver that never connects,
# as when the access point is out of reach.

# Network::WiFi is not defined on POSIX
class WifiConnectTestDriver
  module Auth
    OPEN = 0
    WPA2_MIXED_PSK = 1
  end

  @attempts = 0
  @signal = nil

  class << self
    attr_accessor :attempts, :signal

    # Machine.poll_signal while the test runs: the pending signal, once
    def take_signal
      signal = @signal
      @signal = nil
      signal
    end

    def initialized?
      true
    end

    def enable_sta_mode
    end

    def connect_timeout(_ssid, _password, _auth, _timeout)
      @attempts += 1
      # So that a test fails instead of retrying forever
      raise "still retrying after #{@attempts} attempts" if 3 < @attempts
      # Ctrl-C on the console during the first attempt
      @signal = :INT if @attempts == 1
      false
    end
  end
end

# The script reads its period even with watchdog: false
unless Object.const_defined?(:Watchdog)
  module Watchdog
    RP2040_MAX_ENABLE_MS = 8388
  end
end

module Network
  WiFi = WifiConnectTestDriver unless const_defined?(:WiFi)
  unless const_defined?(:ConnectTimeout)
    class ConnectTimeout < StandardError
    end
  end
end


class WifiConnectTest < Picotest::Test
  CONFIG_PATH = "/tmp/picoruby_wifi_connect_test.yml"
  # The test runner puts the gem's directory on the load path
  SCRIPT = "#{$LOAD_PATH[0]}/shell_executables/wifi_connect.rb"

  def setup
    File.open(CONFIG_PATH, "w") do |f|
      f.write("country_code: \"JP\"\nwifi:\n  ssid: \"nowhere\"\n  encoded_password: \"\"\n" \
              "  auto_connect: true\n  retry_if_failed: true\n  watchdog: false\n")
    end
    @saved_path = ENV["WIFI_CONFIG_PATH"]
    ENV["WIFI_CONFIG_PATH"] = CONFIG_PATH
    ARGV.clear
    WifiConnectTestDriver.attempts = 0
    WifiConnectTestDriver.signal = nil
    class << Machine
      alias_method :__wifi_connect_test_poll_signal, :poll_signal
      def poll_signal
        WifiConnectTestDriver.take_signal
      end
    end
  end

  def teardown
    class << Machine
      alias_method :poll_signal, :__wifi_connect_test_poll_signal
    end
    ENV["WIFI_CONFIG_PATH"] = @saved_path
    File.unlink(CONFIG_PATH) if File.file?(CONFIG_PATH)
  end

  def test_ctrl_c_ends_the_retries
    load SCRIPT
    # It gave up before a second attempt
    assert_equal(1, WifiConnectTestDriver.attempts)
    assert_nil(WifiConnectTestDriver.signal)
  end
end
