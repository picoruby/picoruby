# The expected values come from CRuby 4.0.10.
class IOEncodingTest < Picotest::Test
  def setup
    @path = "#{ENV['TMPDIR'] || '/tmp'}/picoruby_io_encoding_test_#{rand(1_000_000)}.txt"
    File.open(@path, "w") { |f| f.write("hi") }
  end

  def teardown
    File.unlink(@path) if File.exist?(@path)
  end

  # Reline's form (reline/io/ansi.rb): the encoding of the input
  def test_stdin
    assert_equal Encoding::UTF_8, $stdin.external_encoding || Encoding.default_external
    assert_nil $stdin.internal_encoding
  end

  def test_text_mode
    File.open(@path) { |f| assert_equal Encoding::UTF_8, f.external_encoding }
  end

  def test_binary_mode
    File.open(@path, "rb") { |f| assert_equal Encoding::BINARY, f.external_encoding }
    File.open(@path, "r:BINARY") { |f| assert_equal Encoding::BINARY, f.external_encoding }
    File.open(@path, "wb") { |f| assert_equal Encoding::BINARY, f.external_encoding }
  end

  def test_binmode
    File.open(@path) do |f|
      f.binmode
      assert_equal Encoding::BINARY, f.external_encoding
    end
  end

  # IRB's form (irb/init.rb): the encoding Reline needs, on each stream
  def test_set_encoding_utf8
    File.open(@path) do |f|
      assert_true f.set_encoding("UTF-8", nil).equal?(f)
      assert_equal Encoding::UTF_8, f.external_encoding
    end
  end

  def test_set_encoding_binary
    File.open(@path, "w") { |f| f.write("\u3042") }
    File.open(@path) do |f|
      f.set_encoding(Encoding::BINARY)
      assert_equal Encoding::BINARY, f.external_encoding
      assert_equal "\xE3".b, f.getc
    end
  end

  def test_set_encoding_ext_and_int_in_one_string
    File.open(@path) do |f|
      f.set_encoding("ASCII-8BIT:UTF-8")
      assert_equal Encoding::BINARY, f.external_encoding
      assert_nil f.internal_encoding
    end
  end

  def test_set_encoding_nil
    File.open(@path) do |f|
      f.set_encoding(nil)
      assert_equal Encoding::UTF_8, f.external_encoding
    end
  end

  # CRuby warns and ignores the name
  def test_set_encoding_unknown_name
    File.open(@path) do |f|
      assert_true f.set_encoding("NO-SUCH").equal?(f)
      assert_equal Encoding::UTF_8, f.external_encoding
    end
  end

  # Not as CRuby, which reads UTF-8 from then on: mruby-io cannot leave
  # binary mode
  def test_set_encoding_cannot_leave_binary_mode
    File.open(@path, "rb") do |f|
      assert_raise(IOError, "binary mode cannot be undone on this stream") { f.set_encoding("UTF-8") }
    end
  end
end
