class MatchDataDupTest < Picotest::Test
  # a copy has the capture positions of its own (issue #614)
  def test_dup_has_the_groups
    m = /(\w+)@(\w+)/.match("mail: me@host.")
    copy = m.dup
    assert_equal("me@host", copy[0])
    assert_equal("me", copy[1])
    assert_equal("host", copy[2])
    assert_equal("mail: ", copy.pre_match)
    assert_equal(".", copy.post_match)
    assert_equal(6, copy.begin(0))
    assert_equal(13, copy.end(0))
  end

  def test_dup_keeps_the_string_and_the_regexp
    m = /b(c)/.match("abcd")
    copy = m.dup
    assert_equal("abcd", copy.string)
    assert_equal("b(c)", copy.regexp.source)
    assert_equal(["bc", "c"], copy.to_a)
  end

  def test_dup_of_a_match_on_multibyte_text
    m = /い(う)/.match("あいうえ")
    copy = m.dup
    assert_equal("う", copy[1])
    assert_equal(1, copy.begin(0))
  end

  def test_clone
    return if RUBY_ENGINE == "mruby/c"   # mruby/c has no clone
    copy = /x+/.match("axxb").clone
    assert_equal("xx", copy[0])
  end

  # the copy outlives the original
  def test_copy_after_the_original_is_gone
    copy = /q(r)/.match("pqrs").dup
    GC.start if Object.const_defined?(:GC)
    assert_equal("r", copy[1])
  end
end
