class RegexpBytePatternTest < Picotest::Test
  # an n pattern is read by byte: \xHH past 0x7F is that byte, and a
  # literal high byte is one unit
  def test_high_byte_escape_compiles_under_n
    re = n('[\x80-\xFF]')
    assert_true re.match?("\xC3\xA9".b) if RUBY_ENGINE == "mruby"
    assert_nil re =~ "abc"
  end

  def test_byte_escape_is_one_unit
    return unless RUBY_ENGINE == "mruby"
    assert_equal 1, ("\xC3\xA9".b =~ n('\xA9'))
    assert_equal 0, (n('\xE3\x81\x82') =~ "あ".b)
    assert_equal 6, "ab\xFF\xFEcd".b.scan(n('.')).size
    assert_equal 2, "\xC3\xA9".b.scan(n('.')).size
  end

  def test_octal_byte_escape_under_n
    return unless RUBY_ENGINE == "mruby"
    assert_equal 0, (n('\377') =~ "\xFF".b)
    assert_equal 1, (n('[\200-\377]') =~ "a\xC3".b)
    assert_raise(RegexpError) { Regexp.new('\377') }
  end

  def test_unicode_escape_is_refused_under_n
    # "\\u" rather than '\u': the compiler resolves \u inside single quotes
    assert_raise(RegexpError) { n("\\u00e9") }
    assert_raise(RegexpError) { n("\\u0080") }
    assert_raise(RegexpError) { n("\\u{e9}") }
  end

  # a \u escape below 0x80 names a byte the pattern can hold, as CRuby
  # accepts it under n (/\u0000/n)
  def test_unicode_escape_below_0x80_is_a_byte_under_n
    assert_equal 1, (n("a\\u0000") =~ "xa\0")
    assert_equal 0, (n("\\u007f") =~ "\x7f")
    assert_equal 0, (n("[\\u0000-\\u001f]") =~ "\t")
    return unless RUBY_ENGINE == "mruby"
    assert_equal 0, (n("\\u{0}") =~ "\0\xff".b)
  end

  def test_utf8_escape_still_assembles_without_n
    assert_true Regexp.new('\xC3\xA9').match?("é")
    assert_raise(RegexpError) { Regexp.new('[\x80-\xFF]') }
  end

  def test_lookbehind_by_byte
    return unless RUBY_ENGINE == "mruby"
    assert_equal 1, (n('(?<=\xFF)b') =~ "\xFFb".b)
  end

  def test_backreference_by_byte
    return unless RUBY_ENGINE == "mruby"
    assert_equal 0, (n('(\xC3)\1') =~ "\xC3\xC3".b)
  end

  def test_fold_is_ascii
    return unless RUBY_ENGINE == "mruby"
    assert_equal 0, (Regexp.new('A', "ni") =~ "a".b)
    assert_equal 0, (Regexp.new('\xC3', "ni") =~ "\xC3".b)
    assert_nil(n('A') =~ "a".b)
  end

  def test_word_boundary_treats_high_byte_as_nonword
    return unless RUBY_ENGINE == "mruby"
    assert_equal 1, (n('\bb\b') =~ "\xFFb\xFF".b)
  end

  private

  # a plain /…/n literal reaches the gem without its n until the compiler
  # pin includes mruby/mruby#7911, so the n patterns are built here
  def n(source)
    Regexp.new(source, "n")
  end
end
