# The expected values come from CRuby 4.0.10.
class StringGraphemeTest < Picotest::Test
  def test_clusters
    assert_equal ["e\u0301", "x"], "e\u0301x".grapheme_clusters
    assert_equal ["e\u0301", "👨‍👩‍👧", "🇯🇵", "x"], "e\u0301👨‍👩‍👧🇯🇵x".grapheme_clusters
    assert_equal ["a", "\r\n", "b"], "a\r\nb".grapheme_clusters
  end

  def test_empty
    assert_equal [], "".grapheme_clusters
  end

  # a binary string splits into bytes, CR LF too (unlike /\X/n)
  def test_binary
    assert_equal ["\xC3".b, "\xA9".b], "é".b.grapheme_clusters
    assert_equal ["\r".b, "\n".b], "\r\n".b.grapheme_clusters
    assert_equal "ASCII-8BIT", "é".b.grapheme_clusters[0].encoding.to_s
  end

  # a byte that starts no valid UTF-8 sequence is a cluster of its own
  def test_invalid_utf8
    assert_equal ["a", "\xFF", "b"], "a\xFFb".grapheme_clusters
  end

  # the same clusters as \X
  def test_same_as_x
    s = "क्षि🇯🇵🇺🇸👍🏽\u1100\u1161\u11A8"
    assert_equal s.scan(/\X/), s.grapheme_clusters
  end

  def test_each_grapheme_cluster
    got = []
    assert_equal "e\u0301x", "e\u0301x".each_grapheme_cluster { |g| got << g }
    assert_equal ["e\u0301", "x"], got
    assert_equal ["e\u0301", "x"], "e\u0301x".each_grapheme_cluster.to_a
  end
end
