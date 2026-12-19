# The expected values come from CRuby 4.0.10.
class RegexpExtTest < Picotest::Test
  # combining marks, a ZWJ emoji sequence and a flag are one cluster each
  def test_scan_clusters
    assert_equal ["e\u0301", "👨‍👩‍👧", "🇯🇵"], "e\u0301👨‍👩‍👧🇯🇵".scan(/\X/)
    assert_equal ["日", "本", "語"], "日本語".scan(/\X/)
  end

  # regional indicators pair up; an odd one stands alone
  def test_regional_indicators
    assert_equal 3, "🇯🇵🇺🇸🇫".scan(/\X/).size
  end

  # CR LF is one cluster, by character and by byte
  def test_cr_lf
    assert_equal ["a", "\r\n", "b"], "a\r\nb".scan(/\X/)
    assert_equal ["\r\n"], "\r\n".b.scan(/\X/n)
  end

  # by byte, each other byte is a cluster
  def test_bytes
    assert_equal 2, "é".b.scan(/\X/n).size
  end

  # a Hangul syllable of jamo, and an Indic conjunct (GB9c)
  def test_hangul_and_conjunct
    assert_equal 1, "\u1100\u1161\u11A8".scan(/\X/).size
    assert_equal 1, "क्षि".scan(/\X/).size
  end

  # \X in a pattern with other atoms, groups and anchors
  def test_in_a_pattern
    assert_nil("ab" =~ /b\X/)
    assert_equal 0, ("ab" =~ /a\X/)
    assert_equal 3, ("x👍🏽y" =~ /\X\z/)
    assert_equal ["a\u0301", "b"], "a\u0301b".match(/\A(\X)(\X)\z/).captures
  end

  # Reline's pattern (reline/unicode.rb): an escape sequence or a cluster
  def test_reline_pattern
    re = /\G(?:(\e\[[\x30-\x3f]*[\x20-\x2f]*[a-zA-Z])|(\X))/
    assert_equal ["\e[31m", nil], "\e[31mab".match(re).captures
  end

  # a cluster has no bounded length, so a lookbehind cannot hold one
  def test_lookbehind
    assert_raise(RegexpError) { Regexp.new("(?<=\\X)a") }
  end

  # The bytes of a cluster count as steps. A search that starts at every
  # byte of one long cluster reads it again each time: it stops at the
  # step limit, where CRuby answers false. One pass over it does not.
  def test_long_cluster_counts_against_the_limit
    s = "a" + "\u0301" * 100_000 + "b"
    assert_raise(RegexpError) { s.match?(/\Xz/) }
    assert_equal 2, s.scan(/\X/).size
  end
end
