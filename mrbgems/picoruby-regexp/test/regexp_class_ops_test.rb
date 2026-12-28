class RegexpClassOpsTest < Picotest::Test
  # && inside a class: the characters in both sides, as in Onigmo
  def test_intersection
    assert_equal "last_read", "last read".gsub(/[\W&&[:ascii:]]+/, "_")
    assert_equal ["c", "d", "e"], "abcdef".scan(/[a-f&&c-e]/)
    assert_equal "l", "lmno"[/[a-z&&k-y&&[^m]]+/]
    assert_nil "ABCdef"[/[a-z&&[:upper:]]/]
  end

  def test_intersection_under_a_negated_class
    assert_equal "a", "abc"[/[^a-c&&b]+/]
    assert_equal "é", "é1"[/[^\x00-\x7f&&\W]/]
  end

  def test_intersection_with_case_folding
    assert_equal "B", "aB"[/[a-c&&b]/i]
  end

  # a [...] inside a class is a class of its own: added, or under &&
  def test_nested_classes
    assert_equal "a1", "a1b"[/[a[0-9]]+/]
    assert_equal "a", "a-b_c"[/[a-z&&[^b]]+/]
    assert_equal "bc", "abc1"[/[[^a]&&[a-z]]+/]
  end

  def test_a_single_ampersand_is_literal
    assert_equal "&", "a&b"[/[&]+/]
    assert_equal ["x", "&", "&"], "x&&y".scan(/[&x]/)
  end

  def test_an_unterminated_nested_class
    assert_raise(RegexpError) { Regexp.new("[a[b]") }
  end

  # a - before && ends no range: it is a literal, as at the end of a class
  def test_a_hyphen_before_an_intersection
    assert_equal ["a"], "a-&b".scan(Regexp.new("[a-&&a]"))
    assert_equal ["-"], "+-&".scan(Regexp.new("[+-&&-]"))
    assert_equal [], "a-&".scan(Regexp.new("[a-&&&]"))
  end

  # As in CRuby, a range whose - a class follows stays open past the
  # classes: the next character ends it, and && or the ] drops it
  def test_a_hyphen_before_a_nested_class
    assert_equal ["b"], "0-b[]".scan(Regexp.new("[0-[b]]"))
    assert_equal ["x", "b"], "x0-b".scan(Regexp.new("[x0-[b]]"))
    assert_equal ["0", "-"], "0-b".scan(Regexp.new("[0-[^b]]"))
    assert_equal [":", "x"], "0-:x".scan(Regexp.new("[0-[:x]]"))
    assert_equal ["a", "b", "c", "d"], "abcd-".scan(Regexp.new("[a-[b-c]d]"))
    assert_equal ["a", "b", "d", "x", "y"], "abdxy-".scan(Regexp.new("[a-[x][y]d]"))
    assert_equal ["a", "b", "c", "d", "x"], "abcdx".scan(Regexp.new("[a-[x]\\x64]"))
    assert_equal [], "a-x".scan(Regexp.new("[a-[x]&&a]"))
  end

  def test_a_range_left_open_that_cannot_end
    assert_raise(RegexpError) { Regexp.new("[0-[:alpha:]]") }
    assert_raise(RegexpError) { Regexp.new("[a-[x]\\w]") }
    assert_raise(RegexpError) { Regexp.new("[d-[x]a]") }
    assert_raise(RegexpError) { Regexp.new("[a-[x]-]") }
  end

  def test_a_nested_complement_of_many_ranges
    assert_equal ["b", "z"], "abz".scan(Regexp.new("[a-z&&[^acegikmoqsuwy0246]]"))
    assert_equal ["b", "z", "B"], "abzB".scan(Regexp.new("[a-zA-Z&&[^acegikmoqsuwyACEGIKMOQSUWY02468]]"))
  end

  # a class of many ranges, in no order and with some that overlap
  # the case is folded before the negation, except in a class
  def test_negated_property_ignorecase
    assert_nil(/\P{Upper}/i =~ "a")
    assert_nil(/\p{^Upper}/i =~ "A")
    assert_equal 0, /[\P{Upper}]/i =~ "A"
    assert_equal 0, /\P{Upper}/i =~ "1"
    assert_equal 0, /\P{Upper}/ =~ "a"
  end

  def test_large_class_in_any_order
    # every second letter from U+3041, and the ones between them
    ins = "ぁくそぃけたぅこちぇさっぉしづかすできせ"
    outs = "あいうえおがぎぐげござじずぜぞだぢつてと"
    re = Regexp.new("[" + ins + "]")
    i = 0
    while i < 20
      assert_equal 0, re =~ ins[i]
      assert_nil(re =~ outs[i])
      i += 1
    end
  end

  def test_large_class
    re = /[zxvtrpnljhfdbあ-うえ-おう-え0-51-73]/
    assert_equal "bdfhjlnprtvxz", "abcdefghijklmnopqrstuvwxyz".scan(re).join
    assert_equal "あいうえお", "ぁあいうえおか".scan(re).join
    assert_equal "01234567", "0123456789".scan(re).join
    neg = /[^zxvtrpnljhfdbあ-うえ-おう-え0-51-73]/
    assert_equal "acegikmoqsuwy", "abcdefghijklmnopqrstuvwxyz".scan(neg).join
    assert_equal "ぁか89", "ぁあいうえおか0123456789".scan(neg).join
    assert_equal "BdFz", "aBcdFz".scan(/[zxvtrpnljhfdb]/i).join
  end
end
