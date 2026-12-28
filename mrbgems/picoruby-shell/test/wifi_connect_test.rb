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
  @linked = false
  @ntpdate_started = false
  @polls = 0
  @late_poll = nil
  @pressed_at = 0
  @taken_after = nil
  @pending_at_ntpdate = nil

  class << self
    attr_accessor :attempts, :signal, :taken_by_wait, :app_started, :connects
    attr_accessor :linked, :ntpdate_started, :polls, :late_poll, :taken_after
    attr_accessor :pending_at_ntpdate

    # Machine.poll_signal while the test runs: the pending signal, once
    def take_signal
      signal = @signal
      @taken_after = Machine.board_millis - @pressed_at if signal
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
      if @attempts == 1 && @late_poll.nil?
        @signal = :INT
        @pressed_at = Machine.board_millis
      end
      @connects
    end

    # false: no IP address comes
    def link_connected?
      @linked
    end

    def tcpip_link_status_name
      "UP"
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
    # The scripts load each other by their paths on the device
    alias_method :__wifi_connect_test_load, :load
    def load(path)
      path = WifiConnectTest::SCRIPT if path == "/bin/wifi_connect"
      path = WifiConnectTest::NTPDATE_PATH if path == "/bin/ntpdate"
      __wifi_connect_test_load(path)
    end
  end
end

class WifiConnectTest < Picotest::Test
  # A new directory for each run: teardown removes it
  HOME = "/tmp/picoruby_wifi_connect_test_#{(Time.now.to_f * 1000).to_i}"
  CONFIG_PATH = "#{HOME}/wifi.yml"
  APP_PATH = "#{HOME}/app.rb"
  NTPDATE_PATH = "#{HOME}/ntpdate.rb"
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
    Dir.mkdir(HOME)
    write_config
    write_file(APP_PATH, "WifiConnectTestDriver.app_started = true\n")
    write_file(NTPDATE_PATH, "WifiConnectTestDriver.ntpdate_started = true\n")
    @saved_path = ENV["WIFI_CONFIG_PATH"]
    @saved_home = ENV["HOME"]
    ENV["WIFI_CONFIG_PATH"] = CONFIG_PATH
    ENV["HOME"] = HOME
    # As the boot scripts call it
    ARGV.clear
    ARGV[0] = "--check-auto-connect"
    WifiConnectTestDriver.attempts = 0
    WifiConnectTestDriver.signal = nil
    WifiConnectTestDriver.taken_by_wait = false
    WifiConnectTestDriver.app_started = false
    WifiConnectTestDriver.connects = false
    WifiConnectTestDriver.linked = false
    WifiConnectTestDriver.ntpdate_started = false
    WifiConnectTestDriver.polls = 0
    WifiConnectTestDriver.late_poll = nil
    WifiConnectTestDriver.taken_after = nil
    WifiConnectTestDriver.pending_at_ntpdate = nil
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

  def write_file(path, content)
    File.open(path, "w") { |f| f.write(content) }
  end

  def write_config(retry_if_failed: true, auto_connect: true)
    write_file(CONFIG_PATH,
               "country_code: \"JP\"\nwifi:\n  ssid: \"nowhere\"\n  encoded_password: \"\"\n" \
               "  auto_connect: #{auto_connect}\n  retry_if_failed: #{retry_if_failed}\n  watchdog: false\n")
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
    ARGV.clear
    File.unlink(CONFIG_PATH) if File.exist?(CONFIG_PATH)
    File.unlink(APP_PATH)
    File.unlink(NTPDATE_PATH)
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
    # As soon as the attempt ends, not after the second before the next one
    assert_true(WifiConnectTestDriver.taken_after < 500)
    # Not left set for the next Sandbox#wait, whose program would lose Ctrl-C
    assert_false(Machine.pop_signal_self_manage)
  end

  # The wait of the shell's job takes Ctrl-C and Ctrl-Z there, whatever the
  # arguments. A job has Ctrl-Z trapped.
  def assert_signals_left_to_the_shell
    skip "wifi_connect always takes them on mruby/c" if RUBY_ENGINE == "mruby/c"
    write_config(retry_if_failed: false)
    Signal.trap(:TSTP) { }
    begin
      load SCRIPT
    ensure
      Signal.trap(:TSTP, "DEFAULT")
    end
    assert_equal(1, WifiConnectTestDriver.attempts)
    assert_equal(0, WifiConnectTestDriver.polls)
  end

  def test_signals_are_left_to_the_shell
    ARGV.clear
    assert_signals_left_to_the_shell
  end

  def test_signals_are_left_to_the_shell_with_check_auto_connect
    assert_signals_left_to_the_shell
  end

  # An app.rb can load the script too, without the argument of the boot
  def test_ctrl_c_ends_the_retries_without_the_argument
    ARGV.clear
    load SCRIPT
    assert_wifi_connect_took_ctrl_c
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
    write_config(retry_if_failed: false)
    load SCRIPT
    assert_wifi_connect_took_ctrl_c
  end

  # ntpdate that ends at once: the wait for it does not see Ctrl-C
  def test_ctrl_c_during_the_attempt_that_connects_is_not_left_pending
    WifiConnectTestDriver.connects = true
    WifiConnectTestDriver.linked = true
    load SCRIPT
    assert_true(WifiConnectTestDriver.ntpdate_started)
    assert_wifi_connect_took_ctrl_c
  end

  # On mruby/c, the wait for ntpdate takes a pending Ctrl-C and stops it:
  # the Ctrl-C is gone before ntpdate starts
  def test_ctrl_c_during_the_attempt_that_connects_does_not_reach_ntpdate
    WifiConnectTestDriver.connects = true
    WifiConnectTestDriver.linked = true
    write_file(NTPDATE_PATH, "WifiConnectTestDriver.ntpdate_started = true\n" \
                             "WifiConnectTestDriver.pending_at_ntpdate = WifiConnectTestDriver.signal\n")
    load SCRIPT
    assert_true(WifiConnectTestDriver.ntpdate_started)
    assert_nil(WifiConnectTestDriver.pending_at_ntpdate)
  end

  # Ctrl-C before wifi_connect gets to its first poll, and no attempt
  def assert_no_ctrl_c_left_without_an_attempt
    WifiConnectTestDriver.signal = :INT
    load SCRIPT
    assert_equal(0, WifiConnectTestDriver.attempts)
    assert_nil(WifiConnectTestDriver.signal)
    assert_false(WifiConnectTestDriver.taken_by_wait)
  end

  def test_ctrl_c_is_not_left_pending_by_an_invalid_argument
    ARGV[1] = "--unknown"
    assert_no_ctrl_c_left_without_an_attempt
  end

  def test_ctrl_c_is_not_left_pending_without_a_configuration
    File.unlink(CONFIG_PATH)
    assert_no_ctrl_c_left_without_an_attempt
  end

  def test_ctrl_c_is_not_left_pending_by_an_invalid_configuration
    write_file(CONFIG_PATH, "country_code: \"JP\"\n")
    assert_no_ctrl_c_left_without_an_attempt
  end

  def test_ctrl_c_is_not_left_pending_without_a_country_code
    write_file(CONFIG_PATH, "wifi:\n  ssid: \"nowhere\"\n")
    assert_no_ctrl_c_left_without_an_attempt
  end

  def test_ctrl_c_is_not_left_pending_by_an_exception
    # It would fail the run, though every assertion passes
    skip "femtoruby exits with 1 after an exception in a loaded file, rescued or not" if RUBY_ENGINE == "mruby/c"
    # The driver raises after 3 attempts
    WifiConnectTestDriver.attempts = 3
    WifiConnectTestDriver.late_poll = 1
    message = nil
    begin
      load SCRIPT
    rescue => e
      message = e.message
    end
    assert_equal("still retrying after 4 attempts", message)
    assert_equal(2, WifiConnectTestDriver.polls)
    assert_nil(WifiConnectTestDriver.signal)
  end

  def test_boot_goes_on_to_app_rb_when_auto_connect_is_disabled
    write_config(auto_connect: false)
    Shell::DeviceInstances["GPIO_TRIGGER_NMBLE"] = NotPressed.new
    WifiConnectTestDriver.signal = :INT
    load BOOT_SCRIPT
    assert_equal(0, WifiConnectTestDriver.attempts)
    assert_nil(WifiConnectTestDriver.signal)
    assert_false(WifiConnectTestDriver.taken_by_wait)
    assert_true(WifiConnectTestDriver.app_started)
  end

  # app.rb that ends at once: the wait for it does not see Ctrl-C
  def test_boot_does_not_leave_ctrl_c_to_the_shell
    File.unlink(CONFIG_PATH)
    write_file(APP_PATH, "WifiConnectTestDriver.signal = :INT\n")
    Shell::DeviceInstances["GPIO_TRIGGER_NMBLE"] = NotPressed.new
    load BOOT_SCRIPT
    assert_nil(WifiConnectTestDriver.signal)
    assert_false(WifiConnectTestDriver.taken_by_wait)
  end

  def test_boot_goes_on_to_app_rb_after_ctrl_c
    Shell::DeviceInstances["GPIO_TRIGGER_NMBLE"] = NotPressed.new
    load BOOT_SCRIPT
    assert_wifi_connect_took_ctrl_c
    assert_true(WifiConnectTestDriver.app_started)
    assert_false(Machine.pop_signal_self_manage)
  end
end
