# \K: the match starts here; what comes before it only has to be there
class RegexpKeepTest < Picotest::Test
  def test_keep_moves_the_start_of_the_match
    assert_equal ".", "12. x"[/\d+\K[.)](?=\s|\z)/]
    assert_true(/foo\Kbar/.match?("foobar"))
    m = /foo\Kbar/.match("foobar")
    assert_equal ["foo", "bar", ""], [m.pre_match, m[0], m.post_match]
    assert_equal [3, 6], m.offset(0)
    assert_nil(/foo\Kbar/.match("fobar"))
  end

  def test_keep_and_groups
    assert_equal ["o", "f", "o"], /(f)\K(o)/.match("foobar").to_a
    assert_equal [3, 3], /(?:o\K|f\Ko)+/.match("foobar").offset(0)
    assert_equal [3, 3], /(?<x>o\K)\g<x>/.match("foobar").offset(0)
    # only in the alternative that matched
    assert_equal "bar", "foobar"[/foo\Kbar|foob/]
    assert_equal "foob", "foobar"[/foo\Kbaz|foob/]
  end

  def test_keep_with_a_backreference
    assert_equal [1, 3], /(a)\K\1b/.match("aab").offset(0)
  end

  def test_keep_in_a_lookaround
    assert_equal 3, /(?<=o\K)b/.match("foobar").begin(0)
    assert_equal [0, 1], /(?!f\Kx)f/.match("foo").offset(0)
    assert_equal [3, 4], /(?=foo\K)foob/.match("foobar").offset(0)
    # never past the end of the match
    assert_equal ["", 0], [/(?=foo\K)/.match("foobar")[0], /(?=foo\K)/.match("foobar").begin(0)]
  end

  # it does nothing in a lookbehind, so no match starts before the search
  def test_keep_in_a_lookbehind_does_nothing
    assert_equal [2, 3], /(?<=a\Ka)b/.match("aab").offset(0)
    assert_equal "aaXaaX", "aabaab".gsub(/(?<=a\Ka)b/, "X")
    assert_equal "axxx", "aaaa".gsub(/(?<=\Ka)a/) { "x" }
    assert_equal ["a", "a"], "aaa".scan(/(?<=\Ka)a/)
  end

  # the last place where the pattern matches, not the last start it reports
  def test_keep_and_rindex
    assert_equal 2, "aaa".rindex(/a\Ka/)
    assert_equal 2, "aaaa".rindex(/a\Ka/, 1)
    assert_equal 2, "\u3042\u3042\u3042".rindex(/\u3042\K\u3042/)
    assert_equal 3, "aaa".rindex(/a\K/)
    assert_equal ["aa", "a", ""], "aaa".rpartition(/a\Ka/)
    assert_nil "abc".rindex(/b\Kb/)
  end

  def test_keep_and_split
    assert_equal ["a", "b", "c"], "abc".split(/[a-z]\K/)
    assert_equal ["a", "bc"], "abc".split(/[a-z]\K/, 2)
    assert_equal ["a", "b", "c", ""], "abc".split(/[a-z]\K/, -1)
    assert_equal ["a,", "b,", "c"], "a,b,c".split(/,\K/)
    assert_equal ["a", "a", "a", "a", "bb"], "aabb".split(/(a)\K/)
  end

  def test_keep_in_string_methods
    assert_equal "fooX", "foobar".sub(/foo\Kbar/, "X")
    assert_equal "a-b-", "aXbX".gsub(/[ab]\KX/, "-")
    assert_equal "a-aa-", "aaa".gsub(/a\K/, "-")
    assert_equal ["o"], "foobar".scan(/o\K./)
    assert_equal ["a", "1b", "2"], "a1b2".split(/[a-z]\K/)
    assert_equal 3, "foobar".index(/foo\Kb/)
    assert_equal 3, "abab".rindex(/a\Kb/)
    assert_equal ["fo", "o", "bar"], "foobar".partition(/o\Ko/)
    assert_true "foo".start_with?(/f\Ko/)
    s = "foobar"
    s[/foo\Kb/] = "X"
    assert_equal "fooXar", s
  end
end
