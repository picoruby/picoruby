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
  @taken_by_wait = false
  @app_started = false
  @connects = false
  @polls = 0
  @late_poll = nil

  class << self
    attr_accessor :attempts, :signal, :taken_by_wait, :app_started, :connects
    attr_accessor :polls, :late_poll

    # Machine.poll_signal while the test runs: the pending signal, once
    def take_signal
      signal = @signal
      @polls += 1
      # Ctrl-C right after this poll
      @signal = @polls == @late_poll ? :INT : nil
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
      @signal = :INT if @attempts == 1 && @late_poll.nil?
      @connects
    end

    # No IP address comes
    def link_connected?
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

# The runner also `load`s this file on CRuby to find the test classes, once
# for each target in one process: wrapping load again there would make it
# call itself.
unless RUBY_ENGINE == "ruby"
  module Kernel
    # r2p2.rb loads the script by its path on the device
    alias_method :__wifi_connect_test_load, :load
    def load(path)
      path = WifiConnectTest::SCRIPT if path == "/bin/wifi_connect"
      __wifi_connect_test_load(path)
    end
  end
end

class WifiConnectTest < Picotest::Test
  HOME = "/tmp/picoruby_wifi_connect_test"
  CONFIG_PATH = "#{HOME}/wifi.yml"
  APP_PATH = "#{HOME}/app.rb"
  # The test runner puts the gem's directory on the load path
  SCRIPT = "#{$LOAD_PATH[0]}/shell_executables/wifi_connect.rb"
  BOOT_SCRIPT = "#{$LOAD_PATH[0]}/shell_executables/r2p2.rb"

  class NotPressed
    def low?
      false
    end
  end

  def setup
    # In the test binary that carries every gem, picoruby-vfs routes File to
    # a mounted volume, and the scripts under test are on the host's.
    skip "the scripts are out of reach of picoruby-vfs" if Object.const_defined?(:VFS)
    Dir.mkdir(HOME) unless Dir.exist?(HOME)
    write_config(true)
    File.open(APP_PATH, "w") { |f| f.write("WifiConnectTestDriver.app_started = true\n") }
    @saved_path = ENV["WIFI_CONFIG_PATH"]
    @saved_home = ENV["HOME"]
    ENV["WIFI_CONFIG_PATH"] = CONFIG_PATH
    ENV["HOME"] = HOME
    ARGV.clear
    WifiConnectTestDriver.attempts = 0
    WifiConnectTestDriver.signal = nil
    WifiConnectTestDriver.taken_by_wait = false
    WifiConnectTestDriver.app_started = false
    WifiConnectTestDriver.connects = false
    WifiConnectTestDriver.polls = 0
    WifiConnectTestDriver.late_poll = nil
    class << Machine
      alias_method :__wifi_connect_test_poll_signal, :poll_signal
      def poll_signal
        WifiConnectTestDriver.take_signal
      end
    end
    # Sandbox#wait raises the signal it takes, and then stops the script it
    # waits for (load on mruby/c). wifi_connect does not raise.
    class << Signal
      alias_method :__wifi_connect_test_raise, :raise
      def raise(_signal)
        WifiConnectTestDriver.taken_by_wait = true
      end
    end
    @prepared = true
  end

  def write_config(retry_if_failed)
    File.open(CONFIG_PATH, "w") do |f|
      f.write("country_code: \"JP\"\nwifi:\n  ssid: \"nowhere\"\n  encoded_password: \"\"\n" \
              "  auto_connect: true\n  retry_if_failed: #{retry_if_failed}\n  watchdog: false\n")
    end
  end

  def teardown
    return unless @prepared
    @prepared = false
    class << Signal
      alias_method :raise, :__wifi_connect_test_raise
    end
    class << Machine
      alias_method :poll_signal, :__wifi_connect_test_poll_signal
    end
    ENV["WIFI_CONFIG_PATH"] = @saved_path
    ENV["HOME"] = @saved_home
    File.unlink(CONFIG_PATH)
    File.unlink(APP_PATH)
    Dir.rmdir(HOME)
  end

  def assert_wifi_connect_took_ctrl_c
    # It gave up before a second attempt
    assert_equal(1, WifiConnectTestDriver.attempts)
    assert_nil(WifiConnectTestDriver.signal)
    assert_false(WifiConnectTestDriver.taken_by_wait)
  end

  def test_ctrl_c_ends_the_retries
    load SCRIPT
    assert_wifi_connect_took_ctrl_c
    # Not left set for the next Sandbox#wait, whose program would lose Ctrl-C
    assert_false(Machine.pop_signal_self_manage)
  end

  # Left pending, Ctrl-C would stop the program that r2p2 loads next
  def test_ctrl_c_ends_the_wait_for_an_ip_address
    WifiConnectTestDriver.connects = true
    load SCRIPT
    assert_wifi_connect_took_ctrl_c
  end

  # 1 poll before the attempt, and 20 while it waits for an IP address
  def test_ctrl_c_after_the_last_poll_is_not_left_pending
    WifiConnectTestDriver.connects = true
    WifiConnectTestDriver.late_poll = 21
    load SCRIPT
    assert_equal(22, WifiConnectTestDriver.polls)
    assert_wifi_connect_took_ctrl_c
  end

  def test_ctrl_c_during_the_only_attempt_is_not_left_pending
    write_config(false)
    load SCRIPT
    assert_wifi_connect_took_ctrl_c
  end

  def test_boot_goes_on_to_app_rb_after_ctrl_c
    Shell::DeviceInstances["GPIO_TRIGGER_NMBLE"] = NotPressed.new
    load BOOT_SCRIPT
    assert_wifi_connect_took_ctrl_c
    assert_true(WifiConnectTestDriver.app_started)
    assert_false(Machine.pop_signal_self_manage)
  end
end
