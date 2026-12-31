# What a match takes out of a binary String is binary, as in CRuby. A test
# tells by the length: 日本 is 2 characters and 6 bytes.
class RegexpBinaryResultTest < Picotest::Test
  def binary
    skip "no binary Strings in this VM" unless "".respond_to?(:b) && "日".b.length == 3
    "日本x".b
  end

  def lengths(list) = list.map { |s| s && s.length }

  def test_match_data
    s = binary
    assert_equal 6, s.match(/x/).pre_match.length
    assert_equal 6, s.match(/\A/).post_match.length - 1
    assert_equal 7, s.match(/.+/m)[0].length
    assert_equal [7, 6, nil], lengths(s.match(/(.+)x(y)?/m).to_a)
    assert_equal [6], lengths(s.match(/(.+)x/m).captures)
    assert_equal 6, s.match(/(?<all>.+)x/m).named_captures["all"].length
    assert_equal 6, s.match(/(?<all>.+)x/m)[:all].length
    s =~ /(.+)x/m
    assert_equal 6, $1.length
    s =~ /x/
    assert_equal 6, $`.length
  end

  def test_sub_and_gsub
    s = binary
    assert_equal 6, s.sub(/x/, "").length
    assert_equal 6, s.sub("x", "").length
    assert_equal 7, s.gsub(/x/, "y").length
    assert_equal 7, s.gsub("x", "y").length
    assert_equal 7, s.dup.tap { |t| t.sub!(/x/, "y") }.length
    assert_equal 7, s.dup.tap { |t| t.gsub!(/x/, "y") }.length
  end

  # The one with bytes past 0x7F says how the result is read
  def test_a_replacement_of_the_other_kind
    b = binary
    assert_equal 7, "ax".sub(/x/, b.byteslice(0, 6)).length
    assert_equal 7, "ax".gsub("x", b.byteslice(0, 6)).length
    assert_equal 3, "ax".b.sub(/x/, "日本").length
    assert_equal 3, "ax".b.gsub("x", "日本").length
    assert_equal 2, "日x".sub(/x/, "y".b).length
    assert_equal 2, "日x".gsub("x", "y".b).length
  end

  def test_scan_and_split
    s = binary
    assert_equal [7], lengths(s.scan(/.+/m))
    assert_equal [[6]], s.scan(/(.+)x/m).map { |g| lengths(g) }
    assert_equal [6], lengths(s.split(/x/))
    assert_equal [6, 1], lengths((s + "y").split(/x/))
  end

  def test_slice_and_partition
    s = binary
    assert_equal 7, s[/.+/m].length
    assert_equal 6, s[/(.+)x/m, 1].length
    t = s.dup
    assert_equal 1, t.slice!(/x/).length
    assert_equal 6, t.length
    assert_equal 6, s.dup.slice!(/(.+)x/m, 1).length
    assert_equal [6, 1, 0], lengths(s.partition(/x/))
    assert_equal [6, 1, 0], lengths(s.partition("x"))
    assert_equal [6, 1, 0], lengths(s.rpartition(/x/))
  end

  def test_a_utf8_string_gives_utf8
    s = "日本x"
    assert_equal 2, s.match(/x/).pre_match.length
    assert_equal 2, s.sub(/x/, "").length
    assert_equal [2], lengths(s.split(/x/))
    assert_equal [2, 1, 0], lengths(s.partition(/x/))
  end
end
