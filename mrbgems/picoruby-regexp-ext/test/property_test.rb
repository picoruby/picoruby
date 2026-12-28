# The expected values come from CRuby 4.0.10.
class PropertyTest < Picotest::Test
  # the characters of str that the pattern matches
  def chars(str, re)
    str.scan(re).join
  end

  STR = "aÉǅʰあ\u0301\u0903\u20DD1Ⅷ²_-(»«)!+€^©\u00A0\u2028\u2029\n\u200D\uE000"

  def test_general_category
    assert_equal "a", chars(STR, /\p{Ll}/)
    assert_equal "É", chars(STR, /\p{Lu}/)
    assert_equal "ǅ", chars(STR, /\p{Lt}/)
    assert_equal "ʰ", chars(STR, /\p{Lm}/)
    assert_equal "あ", chars(STR, /\p{Lo}/)
    assert_equal "\u0301", chars(STR, /\p{Mn}/)
    assert_equal "\u0903", chars(STR, /\p{Mc}/)
    assert_equal "\u20DD", chars(STR, /\p{Me}/)
    assert_equal "1", chars(STR, /\p{Nd}/)
    assert_equal "Ⅷ", chars(STR, /\p{Nl}/)
    assert_equal "²", chars(STR, /\p{No}/)
    assert_equal "_", chars(STR, /\p{Pc}/)
    assert_equal "-", chars(STR, /\p{Pd}/)
    assert_equal "(", chars(STR, /\p{Ps}/)
    assert_equal ")", chars(STR, /\p{Pe}/)
    assert_equal "«", chars(STR, /\p{Pi}/)
    assert_equal "»", chars(STR, /\p{Pf}/)
    assert_equal "!", chars(STR, /\p{Po}/)
    assert_equal "+", chars(STR, /\p{Sm}/)
    assert_equal "€", chars(STR, /\p{Sc}/)
    assert_equal "^", chars(STR, /\p{Sk}/)
    assert_equal "©", chars(STR, /\p{So}/)
    assert_equal "\u00A0", chars(STR, /\p{Zs}/)
    assert_equal "\u2028", chars(STR, /\p{Zl}/)
    assert_equal "\u2029", chars(STR, /\p{Zp}/)
    assert_equal "\n", chars(STR, /\p{Cc}/)
    assert_equal "\u200D", chars(STR, /\p{Cf}/)
    assert_equal "\uE000", chars(STR, /\p{Co}/)
    assert_equal "\u0378", chars("a\u0378", /\p{Cn}/)
    # no character of a String is a surrogate
    assert_equal "", chars(STR, /\p{Cs}/)
  end

  def test_group_of_categories
    assert_equal "aÉǅʰあ", chars(STR, /\p{L}/)
    assert_equal "aÉǅ", chars(STR, /\p{LC}/)
    assert_equal "\u0301\u0903\u20DD", chars(STR, /\p{M}/)
    assert_equal "1Ⅷ²", chars(STR, /\p{N}/)
    assert_equal "_-(»«)!", chars(STR, /\p{P}/)
    assert_equal "+€^©", chars(STR, /\p{S}/)
    assert_equal "\u00A0\u2028\u2029", chars(STR, /\p{Z}/)
    assert_equal "\n\u200D\uE000", chars(STR, /\p{C}/)
  end

  # by the long name too, in any case and with a space, `_` or `-` anywhere
  def test_names
    assert_equal "aÉǅʰあ", chars(STR, /\p{Letter}/)
    assert_equal "É", chars(STR, /\p{Uppercase_Letter}/)
    assert_equal "É", chars(STR, /\p{uppercase letter}/)
    assert_equal "É", chars(STR, /\p{UPPERCASE-LETTER}/)
    assert_equal "É", chars(STR, /\p{lu}/)
    assert_equal "\u0301\u0903\u20DD", chars(STR, /\p{Combining_Mark}/)
    assert_equal "\uE000", chars(STR, /\p{private use}/)
  end

  def test_negated
    assert_equal "bc", chars("\u0301b\u0301c", /\P{M}/)
    assert_equal "bc", chars("\u0301b\u0301c", /\p{^M}/)
    assert_equal "\u0301\u0301", chars("\u0301b\u0301c", /\P{^M}/)
    assert_equal "bc", chars("\u0301b\u0301c", /[^\p{M}]/)
  end

  def test_in_a_class
    assert_equal "\u0301ﾞ", chars("a\u0301ﾞb", /[\p{M}ﾞﾟ]/)
    assert_equal "あ1", chars("あ1-", /[\p{Nd}\p{Lo}]/)
    assert_equal "\u0903", chars("a\u0301\u0903", /[\p{M}&&\P{Mn}]/)
    assert_equal "\u0301", chars("a\u0301", /[\p{M}&&[^[:alpha:]]]/)
    assert_equal ["\u0301" * 5], ("a" + "\u0301" * 5 + "b" + "\u0301" * 2).scan(/[\p{M}ﾞﾟ]{3,}/)
  end

  def test_default_ignorable_code_point
    s = "a\u00AD\u034F\u200B\u3164\uFE0F\u{E0100}b"
    assert_equal s[1..-2], chars(s, /\p{Default_Ignorable_Code_Point}/)
    assert_equal s[1..-2], chars(s, /\p{DI}/)
    assert_equal "\u034F\u3164\uFE0F\u{E0100}", chars(s, /[\p{Default_Ignorable_Code_Point}&&\P{Cf}]/)
  end

  # the first and the last character of a category, and those next to them
  def test_edges
    assert_equal "\u0300\u036F", chars("\u02FF\u0300\u036F\u0370", /\p{M}/)
    assert_equal "\u{E01EF}", chars("\u{E01EF}\u{E01F0}", /\p{M}/)
    assert_equal "\0\x1F\x7F\u009F", chars("\0\x1F \x7E\x7F\u009F\u00A0", /\p{Cc}/)
    assert_equal "\u{10FFFD}", chars("\u{10FFFD}", /\p{Co}/)
    assert_equal "\u{10FFFF}", chars("\u{10FFFF}", /\p{Cn}/)
  end

  def test_unknown_name
    assert_raise(RegexpError) { Regexp.new("\\p{Foo}") }
    assert_raise(RegexpError) { Regexp.new("\\p{Letters}") }
    assert_raise(RegexpError) { Regexp.new("\\p{}") }
    assert_raise(RegexpError) { Regexp.new("\\p{Lu") }
    assert_raise(RegexpError) { Regexp.new("\\p{" + "L" * 100 + "}") }
  end

  def test_name_with_nul
    assert_raise(RegexpError) { Regexp.new("\\p{L\0bogus}") }
    assert_raise(RegexpError) { Regexp.new("\\p{DI\0}") }
  end

  # the case is folded before the negation, except in a class
  def test_negated_ignorecase
    assert_nil(/\P{Lu}/i =~ "a")
    assert_nil(/\P{Lu}/i =~ "A")
    assert_nil(/\p{^Lu}/i =~ "a")
    assert_nil(/[^\p{Lu}]/i =~ "a")
    assert_equal 0, /[\P{Lu}]/i =~ "A"
    assert_equal 0, /\P{Lu}/i =~ "1"
    assert_equal 0, /\P{Lu}/ =~ "a"
  end

  # a category is of characters, which a binary String past ASCII has not
  def test_binary_subject
    assert_equal 0, /\p{L}/ =~ "ab".b
    assert_equal "Encoding::CompatibilityError", raised { /\p{L}/ =~ "\xC3\xA9".b }
    assert_equal "Encoding::CompatibilityError", raised { /[^\p{L}]/ =~ "\xE9".b }
  end

  def raised
    yield
    nil
  rescue => e
    e.class.to_s
  end

  # a pattern read by byte has no characters for a category
  def test_byte_pattern
    assert_raise(RegexpError) { Regexp.new("\\p{M}", Regexp::NOENCODING) }
    assert_equal "ab", "ab1"[/\p{Alpha}+/n]
  end
end
