# Kernel#system on a POSIX build with the mruby VM: a command of the host
class KernelSystemTest < Picotest::Test
  def setup
    skip "system runs a job of the shell on this build" if femtoruby?
  end

  def test_true_false_or_nil
    assert_true(system("true"))
    assert_false(system("exit 3"))
    assert_nil(system("picoruby-no-such-command"))
  end

  def test_status
    system("exit 3")
    assert_equal(3, $?.exitstatus)
  end

  # test(1) says what it was given: no shell splits or expands an argument
  def test_arguments
    assert_true(system("test", "a b $HOME", "=", "a b " + "$" + "HOME"))
    assert_false(system("test", "a", "=", "b"))
  end

  def test_environment_and_redirection
    r, w = IO.pipe
    assert_true(system({"PICORUBY_SYSTEM_TEST" => "x y"}, "echo $PICORUBY_SYSTEM_TEST", out: w))
    w.close
    assert_equal("x y\n", r.read)
    r.close
  end
end
