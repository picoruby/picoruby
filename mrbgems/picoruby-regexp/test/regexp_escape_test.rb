class RegexpEscapeTest < Picotest::Test
  # a surrogate is no character
  def test_surrogate_escape
    assert_raise(RegexpError) { Regexp.new("\\uD800") }
    assert_raise(RegexpError) { Regexp.new("[\\u{DFFF}]") }
  end

  # \a is BEL (7) and \e is ESC (27), in a class and out of one
  def test_bell_and_escape_escapes
    assert_equal 0, ("\a" =~ /\a/)
    assert_equal 0, ("\e" =~ /\e/)
    assert_equal 1, ("x\a" =~ /[\a]/)
    assert_equal 1, ("x\e" =~ /[\e]/)
    assert_nil("\a" =~ /[^\a\e]/)
    # Reline's pattern of an OSC sequence (reline/unicode.rb)
    osc = /\e\]\d+(?:;[^;\a\e]+)*(?:\a|\e\\)/
    assert_equal 0, ("\e]0;title\a" =~ osc)
    assert_equal 0, ("\e]8;id;url\e\\" =~ osc)
  end
end
