class RegexpByteModeTest < Picotest::Test
  def setup
    @s = "ab\xFF\xFEcd".b
  end

  def test_binary_subject_is_matched_by_byte
    return unless RUBY_ENGINE == "mruby"
    assert_true(/b..c/.match?(@s))
    assert_false(/b.c/.match?(@s))
    assert_equal 4, /c/.match(@s).begin(0)
    assert_equal 4, (@s =~ /c/)
    assert_equal 4, /c/.match(@s).pre_match.bytesize
    assert_equal "\xA9".b, /./.match("\xC3\xA9".b).post_match
    assert_equal 1, /./.match("\xC3\xA9".b).end(0)
    assert_equal [0, 1], /./.match("\xC3\xA9".b).offset(0)
    assert_true /./.match("\xC3\xA9".b).__bytes?
    assert_false /./.match("é").__bytes?
  end

  def test_string_methods_report_byte_offsets
    return unless RUBY_ENGINE == "mruby"
    assert_equal 3, @s.rindex(n('[\xFF\xFE]'))
    assert_equal ["ab", "\xFF".b, "\xFEcd".b], @s.partition(n('\xFF'))
    assert_equal "\xFFc".b, "ab\xFFcd".b.slice(n('\xFF.'))
    assert_equal "c", "ab\xFFcd".b[/c/]
  end

  def test_negative_position_in_bytes
    return unless RUBY_ENGINE == "mruby"
    assert_equal 4, @s.index(/c/, -3)
    assert_equal 4, /c/.match(@s, -3).begin(0)
  end

  def test_ascii_n_regexp_matches_utf8_as_characters
    re = n('[&;] *')
    assert_equal 1, ("é&x" =~ re)
    assert_equal ["é", "x"], "é&x".split(re)
  end

  def test_binary_regexp_against_utf8_string_raises
    re = n('[\x80-\xff]')
    assert_nil re =~ "abc"
    e = raised { re =~ "é" }
    # a build without Encoding (femtoruby's test build) raises ArgumentError;
    # defined?(Encoding) itself needs a helper that build lacks
    expected = RUBY_ENGINE == "mruby" ? Encoding::CompatibilityError : ArgumentError
    assert_equal expected, e.class
    assert_equal "incompatible encoding regexp match (BINARY (ASCII-8BIT) regexp with UTF-8 string)", e.message
    assert_equal expected, raised { n('\xE3\x81\x82') =~ "あ" }.class
  end

  def test_utf8_regexp_against_binary_string_raises
    return unless RUBY_ENGINE == "mruby"
    e = raised { /é/ =~ "\xC3\xA9".b }
    assert_equal Encoding::CompatibilityError, e.class
    assert_equal "incompatible encoding regexp match (UTF-8 regexp with BINARY (ASCII-8BIT) string)", e.message
    assert_nil(/a/ =~ "\xff".b)
    assert_nil(/é/ =~ "abc".b)
  end

  def test_complement_class_is_not_high
    return unless RUBY_ENGINE == "mruby"
    assert_equal 0, (/[\Wa]/ =~ "\xff".b)
  end

  def test_binary_pattern_string_is_a_byte_regexp
    return unless RUBY_ENGINE == "mruby"
    re = Regexp.new("\xff".b)
    assert_true re.__bytes?
    assert_equal Regexp::FIXEDENCODING, re.options
    assert_equal "\xFE".b, "\xff\xfe".b.gsub("\xff".b, "")
    assert_equal "X\xFE".b, "\xff\xfe".b.sub(n('\xff'), "X")
    assert_true "\xff".b.__binary?
    assert_false "x".__binary?
  end

  def test_union_carries_the_byte_mode
    re = Regexp.union(n('[\x80-\xFF]'), /a/)
    assert_true re.__bytes?
    assert_true re.match?("\xC3".b) if RUBY_ENGINE == "mruby"
    assert_true re.match?("a")
    assert_false Regexp.union(/a/, /b/).__bytes?
  end

  def test_union_with_all_ascii_byte_patterns_stays_utf8
    re = Regexp.union(n('a'), "é")
    assert_false re.__bytes?
    assert_equal 0, (re =~ "é")
    assert_equal "/(?-mix:a)|b/", Regexp.union(n('a'), "b").inspect
    return unless RUBY_ENGINE == "mruby"
    assert_equal 0, (Regexp.union("a".b, "é") =~ "é")
  end

  private

  def n(source)
    Regexp.new(source, "n")
  end

  # the exception the block raises, or nil
  def raised
    yield
    nil
  rescue Exception => e
    e
  end
end
