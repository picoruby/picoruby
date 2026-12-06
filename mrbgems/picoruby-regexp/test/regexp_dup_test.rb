class RegexpDupTest < Picotest::Test
  # a copy compiles the source again: it matches as the original does,
  # with a program of its own (issue #614)
  def test_dup_matches_as_the_original
    re = /a(b+)/i
    copy = re.dup
    assert_equal(1, copy =~ "xABB")
    assert_equal("ABB", copy.match("xABB")[0])
    assert_equal("a(b+)", copy.source)
    assert_equal(re.options, copy.options)
    assert_true(re == copy)
  end

  def test_dup_of_a_regexp_from_a_string
    copy = Regexp.new("x.z").dup
    assert_true(copy.match?("xyz"))
    assert_false(copy.match?("xz"))
  end

  def test_clone
    return if RUBY_ENGINE == "mruby/c"   # mruby/c has no clone
    copy = /b+/.clone
    assert_equal("bb", copy.match("abbc")[0])
  end

  # the copy outlives the original
  def test_copy_after_the_original_is_gone
    copy = Regexp.new("q" + "r").dup
    GC.start if Object.const_defined?(:GC)
    assert_true(copy.match?("qr"))
  end
end
