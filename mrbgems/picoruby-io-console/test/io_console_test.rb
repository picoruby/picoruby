# raw and cooked give back the terminal whatever the block does. The
# test's stdin is no terminal, so the termios calls change nothing; what
# is checked is what the methods return and raise.
class IOConsoleTest < Picotest::Test
  def test_raw_returns_the_block_value
    assert_equal 42, STDIN.raw { 42 }
  end

  def test_raw_yields_the_io
    assert_equal STDIN, STDIN.raw { |io| io }
  end

  # an exception of the block goes on to the caller
  def test_raw_passes_an_exception
    assert_raise(RuntimeError) { STDIN.raw { raise "in raw" } }
  end

  # Reline's form: CRuby's keywords are taken
  def test_raw_takes_keywords
    assert_equal :ok, STDIN.raw(intr: true) { :ok }
  end

  def test_cooked_returns_the_block_value
    assert_equal 42, STDIN.cooked { 42 }
  end

  def test_cooked_passes_an_exception
    assert_raise(RuntimeError) { STDIN.cooked { raise "in cooked" } }
  end

  # winsize is POSIX only (mruby VM). A file is no terminal: CRuby raises
  # Errno::ENOTTY, a SystemCallError, which Reline rescues. assert_raise
  # takes the exact class. A build without mruby-errno (wasm) has no Errno,
  # and the File of picoruby-vfs (the picoruby binary) opens no file until
  # a volume is mounted.
  def test_winsize_off_a_terminal
    return unless STDIN.respond_to?(:winsize)
    return unless Object.const_defined?(:Errno)
    return if Object.const_defined?(:VFS)
    path = "#{ENV['TMPDIR'] || '/tmp'}/picoruby_io_console_test_#{rand(1_000_000)}.txt"
    File.open(path, "w") { |f| f.write("x") }
    begin
      File.open(path) do |f|
        assert_raise(Errno::ENOTTY) { f.winsize }
        assert_raise(Errno::ENOTTY) { f.winsize = [24, 80] }
      end
    ensure
      File.unlink(path)
    end
  end
end
