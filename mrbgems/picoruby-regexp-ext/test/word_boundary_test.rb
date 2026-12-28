# The expected values come from CRuby 4.0.10.
class WordBoundaryTest < Picotest::Test
  def test_a_letter_beyond_ascii_is_of_a_word
    assert_equal "Über Ñoño", "über ñoño".gsub(/\b[[:lower:]ñü]/) { |m| { "ü" => "Ü", "ñ" => "Ñ" }[m] || m.upcase }
    assert_equal [], "über ñoño".scan(/\b[a-z]/)
    assert_equal "ü|b|e|r", "über".gsub(/\B/, "|")
    assert_equal "|猫| |a|", "猫 a".gsub(/\b/, "|")
    assert_true "猫".match?(/\b猫\z/)
    assert_nil "aé" =~ /\bé/
  end

  # the characters of str that are a word on their own
  def words(str)
    str.chars.select { |c| c.match?(/\b/) }.join
  end

  def test_what_is_of_a_word
    assert_equal "aÉǅʰあ1٣Ⅷ_‿ⓐ²¼", words("aÉǅʰあ1٣Ⅷ_‿ⓐ²¼-(«!+€^©№ 　😀")
    assert_equal "\u0301\u0903\u20DD\u200D", words("\u0301\u0903\u20DD\u200D\u200B\u00A0\u2028")
    assert_equal "\u{10400}\u{20000}\u{1F130}", words("\u{10400}\u{20000}\u{1F130}\u{1F600}")
  end

  # as in CRuby, \w is not \b's word
  def test_w_stays_ascii
    assert_nil "é" =~ /\w/
    assert_equal 0, "é" =~ /\b/
  end

  def test_inside_a_lookbehind_and_with_a_backreference
    assert_equal 2, "é b" =~ /(?<=\b)b/
    assert_equal "éé", "aéé éé"[/\b(é)\1\b/]
    assert_equal 4, "aéé éé" =~ /\b(é)\1\b/
  end

  def test_four_byte_characters
    assert_equal ["\u{20000}\u{20001}"], "\u{20000}\u{20001} \u{1F600}".scan(/\b.+?\b/)[0, 1]
  end

  # Not in CRuby, which raises on such a String
  def test_a_broken_sequence_is_no_character
    ["\xC3", "\xE3\x81", "\xF0\xA0\x80", "\x80", "\xBF\x80\x80", "\xC3-", "\xFF",
     "\xE0\x83\xA9", "\xF0\x80\x83\xA9", "\xED\xA0\x80"].each do |str|
      assert_false str.match?(/\b/)
    end
    assert_equal 0, "a\xBF\x80" =~ /a\b/
    assert_nil "a\x80" =~ /\b\z/
    assert_nil "\xC3\xA9\x80" =~ /\b\z/
  end

  def test_by_byte_only_ascii_is_of_a_word
    assert_false "\xC3\xA9".b.match?(/\b/n)
    assert_equal 2, "\xC3\xA9a".b =~ /\b/n
  end
end
