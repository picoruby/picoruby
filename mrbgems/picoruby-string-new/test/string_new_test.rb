# The expected values come from CRuby 4.0.10.
class StringNewTest < Picotest::Test
  # Reline's form (reline/io/ansi.rb)
  def test_encoding_with_a_source
    s = String.new("\e[200~", encoding: Encoding::ASCII_8BIT)
    assert_equal "\e[200~", s
    assert_equal Encoding::ASCII_8BIT, s.encoding
  end

  def test_encoding_without_a_source
    s = String.new(encoding: "BINARY")
    assert_equal "", s
    assert_equal Encoding::ASCII_8BIT, s.encoding
  end

  def test_capacity
    assert_equal "あ", String.new("あ", capacity: 100)
    assert_equal "", String.new(capacity: 10)
    assert_raise(TypeError) { String.new(capacity: "x") }
  end

  def test_unknown_encoding
    assert_raise(ArgumentError) { String.new(encoding: "nope") }
  end

  # the source stays as it was, and a non-String one is an error, as before
  def test_source
    src = "x"
    t = String.new(src)
    t << "y"
    assert_equal "x", src
    assert_equal "xy", t
    assert_raise(TypeError) { String.new(1) }
  end
end
