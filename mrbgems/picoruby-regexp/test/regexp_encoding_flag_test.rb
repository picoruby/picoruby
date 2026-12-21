class RegexpEncodingFlagTest < Picotest::Test
  # the encoding flags of a literal (n, e, s, u) arrive in the options
  # string; the pattern reads the same, and options records them as CRuby
  def test_n_is_noencoding
    re = Regexp.new("ab", "n")
    assert_true re.match?("ab")
    assert_equal Regexp::NOENCODING, re.options
    assert_equal 32, Regexp::NOENCODING
  end

  def test_u_e_s_are_fixedencoding
    assert_equal Regexp::FIXEDENCODING, Regexp.new("a", "u").options
    assert_equal Regexp::FIXEDENCODING, Regexp.new("a", "e").options
    assert_equal Regexp::FIXEDENCODING, Regexp.new("a", "s").options
    assert_equal 16, Regexp::FIXEDENCODING
  end

  def test_encoding_letter_beside_the_others
    re = Regexp.new("ab", "in")
    assert_true re.match?("AB")
    assert_equal Regexp::IGNORECASE | Regexp::NOENCODING, re.options
    assert_true re.casefold?
    assert_equal Regexp::MULTILINE | Regexp::NOENCODING, Regexp.new("a", "nm").options
  end

  def test_integer_options_keep_the_encoding_bits
    assert_equal Regexp::NOENCODING, Regexp.new("a", Regexp::NOENCODING).options
    assert_equal Regexp::IGNORECASE | Regexp::FIXEDENCODING, Regexp.new("a", 17).options
    assert_equal 0, Regexp.new("a", 64).options
  end

  def test_inspect_and_to_s
    assert_equal "/ab/n", Regexp.new("ab", "n").inspect
    assert_equal "/ab/in", Regexp.new("ab", "in").inspect
    assert_equal "/ab/", Regexp.new("ab", "u").inspect
    assert_equal "(?-mix:ab)", Regexp.new("ab", "n").to_s
  end

  def test_interpolated_literal_with_n
    tail = "b"
    re = /a#{tail}/n
    assert_true re.match?("ab")
    assert_equal Regexp::NOENCODING, re.options
  end

  def test_unknown_letter_still_raises
    assert_raise(ArgumentError) { Regexp.new("a", "q") }
    assert_raise(ArgumentError) { Regexp.new("a", "nq") }
  end
end
