# split where the pattern matches the empty string
class RegexpSplitEmptyTest < Picotest::Test
  def test_the_end_is_a_piece_with_a_negative_limit
    assert_equal ["a", "b", "c", ""], "abc".split(Regexp.new(""), -1)
    assert_equal ["a", "b", "c"], "abc".split(Regexp.new(""))
    assert_equal ["a", "bc"], "abc".split(Regexp.new(""), 2)
    assert_equal ["\u3042", "\u3044", ""], "\u3042\u3044".split(Regexp.new(""), -1)
    assert_equal ["abc", ""], "abc".split(/$/, -1)
    assert_equal ["a", "bc"], "abc".split(/(?=b)/, -1)
  end

  def test_the_groups_of_an_empty_match
    assert_equal ["a", "", "b"], "ab".split(/()/)
    assert_equal ["ab", "b", "c"], "abc".split(/(?<=(b))/)
    assert_equal ["a", "b", "c"], "abc".split(/(x)?/)
    assert_equal ["a", "b", "c"], "abc".split(/(b)?/)
  end
end
