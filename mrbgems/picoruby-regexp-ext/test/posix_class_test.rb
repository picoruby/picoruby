# The expected values come from CRuby 4.0.10.
class PosixClassTest < Picotest::Test
  STR = "aÉéǅあ\u0301٣Ⅷ_²\u00a0\u3000。«€\u200b\u0085 -$"

  def both(expected, name)
    assert_equal expected, STR.scan(Regexp.new("[[:#{name}:]]")).join
    assert_equal expected, STR.scan(Regexp.new("\\p{#{name}}")).join
  end

  def test_each_class
    both "aÉéǅあⅧ", "alpha"
    both "aé", "lower"
    both "ÉⅧ", "upper"
    both "aÉéǅあ٣Ⅷ", "alnum"
    both "aÉéǅあ\u0301٣Ⅷ_", "word"
    both "٣", "digit"
    both "\u00a0\u3000\u0085 ", "space"
    both "\u00a0\u3000 ", "blank"
    both "\u0085", "cntrl"
    both "aÉéǅあ\u0301٣Ⅷ_²。«€\u200b-$", "graph"
    both "aÉéǅあ\u0301٣Ⅷ_²\u00a0\u3000。«€\u200b -$", "print"
    both "a", "xdigit"
  end

  # $+<=>^`|~ are of [[:punct:]] only
  def test_punct
    assert_equal "_。«-$", STR.scan(/[[:punct:]]/).join
    assert_equal "_。«-", STR.scan(/\p{Punct}/).join
    assert_equal "", "$+<=>^`|~".scan(/\p{Punct}/).join
  end

  def test_negated_and_inside_a_class
    assert_equal "\u0301٣_²\u00a0\u3000。«€\u200b\u0085 -$", STR.scan(/[[:^alpha:]]/).join
    assert_equal "\u0301٣_²\u00a0\u3000。«€\u200b\u0085 -$", STR.scan(/\P{Alpha}/).join
    assert_equal "\u00a0\u3000\u0085", STR.scan(/[[:space:]&&[^ ]]/).join
    assert_equal "名前_1", "名前 _1!".gsub(/[^-[[:word:]]]/, "")
    assert_true "\u3000 \n".match?(/\A[[:space:]]*\z/)
  end

  def test_other_names
    assert_equal "aÉéǅあⅧ", STR.scan(/\p{Alphabetic}/).join
    assert_equal "aé", STR.scan(/\p{Lowercase}/).join
    assert_equal "ÉⅧ", STR.scan(/\p{Uppercase}/).join
    assert_equal "\u00a0\u3000\u0085 ", STR.scan(/\p{White_Space}/).join
  end

  # \x85, \xA0 and \xE9 are no space and no letter in a binary String
  def test_a_binary_string
    str = "a\x85\xA0\xE9 ".b
    assert_equal " ".b, str.scan(/[[:space:]]/).join
    assert_equal "a\x85\xA0\xE9".b, str.scan(/[[:^space:]]/).join
    assert_equal "a\x85\xA0\xE9".b, str.scan(/[^[:space:]]/).join
    assert_equal "a".b, str.scan(/[[:alpha:]]/).join
    assert_equal "a ".b, str.scan(/[[:print:]]/).join
    assert_equal "".b, str.scan(/[[:cntrl:]]/).join
    assert_equal "a".b, str.scan(/[[:alpha:]]/n).join
    raised = begin
      str.scan(/\p{Space}/)
    rescue => e
      e.class.to_s
    end
    assert_equal "Encoding::CompatibilityError", raised
  end
end
