# shell_executables/r2p2.rb, which loads app.mrb or app.rb at boot

class R2p2Test < Picotest::Test
  # A new directory for each run: teardown removes it
  HOME = "/tmp/picoruby_r2p2_test_#{(Time.now.to_f * 1000).to_i}"
  APP_PATH = "#{HOME}/app.rb"
  # The test runner puts the gem's directory on the load path
  SCRIPT = "#{$LOAD_PATH[0]}/shell_executables/r2p2.rb"

  def setup
    # picoruby-vfs routes File to a mounted volume, and the script is on the host's
    skip "the script is out of reach of picoruby-vfs" if Object.const_defined?(:VFS)
    # It would fail the run, though every assertion passes
    skip "femtoruby exits with 1 after an exception in a loaded file, rescued or not" if RUBY_ENGINE == "mruby/c"
    Dir.mkdir(HOME)
    @saved_home = ENV["HOME"]
    ENV["HOME"] = HOME
    @prepared = true
  end

  def teardown
    return unless @prepared
    @prepared = false
    ENV["HOME"] = @saved_home
    File.unlink(APP_PATH) if File.exist?(APP_PATH)
    Dir.unlink(HOME)
  end

  def test_standard_error_in_app_rb_does_not_leave_the_script
    assert_nil(exception_out_of_the_script("RuntimeError"))
  end

  # NoMemoryError and Interrupt are not StandardErrors. One that leaves
  # the script ends the main task, and the shell does not start.
  def test_no_memory_error_in_app_rb_does_not_leave_the_script
    assert_nil(exception_out_of_the_script("NoMemoryError"))
  end

  def test_interrupt_in_app_rb_does_not_leave_the_script
    assert_nil(exception_out_of_the_script("Interrupt"))
  end

  private

  def exception_out_of_the_script(name)
    File.open(APP_PATH, "w") { |f| f.write("raise #{name}, 'from app.rb'\n") }
    load SCRIPT
    nil
  rescue Exception => e
    e.class
  end
end
