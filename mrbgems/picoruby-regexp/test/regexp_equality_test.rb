class RegexpEqualityTest < Picotest::Test
  # two Regexps are equal when their source and options are, as in CRuby;
  # thor decides "append" or "insert" with `flag == /\z/`
  def test_same_source_and_options_are_equal
    assert_true(/a/ == /a/)
    assert_true(/\z/ == /\z/)
    assert_true(Regexp.new("ab", "i") == /ab/i)
    assert_true(/a/.eql?(/a/))
  end

  def test_different_source_or_options_are_not
    assert_false(/a/ == /b/)
    assert_false(/a/ == /a/i)
    assert_false(/a/ == /a/n)
    assert_false(/a/.eql?(/a/m))
  end

  def test_not_equal_to_a_string_of_the_source
    assert_false(/a/ == "a")
    assert_false(/a/.eql?("a"))
  end

  def test_hash_follows_equality
    assert_equal(/a/.hash, /a/.hash)
    assert_equal(/a/i.hash, Regexp.new("a", "i").hash)
    assert_not_equal(/a/.hash, /a/i.hash)
  end

  # mruby/c's Hash does not ask a key for hash and eql?
  def test_as_a_hash_key
    return unless RUBY_ENGINE == "mruby"
    h = { /a/ => 1 }
    assert_equal 1, h[/a/]
    assert_nil h[/a/i]
  end
end
