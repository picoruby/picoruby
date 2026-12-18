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
end
