class RegexpAsetTest < Picotest::Test
  def setup
    require 'regexp'
  end

  def test_aset_replaces_the_first_match
    s = "hello"
    assert_equal("L", (s[/l+/] = "L"))
    assert_equal "heLo", s
    s[/x*/] = "Z"
    assert_equal "ZheLo", s
    s = "abc"
    s[/b/] += "!"
    assert_equal "ab!c", s
    s = "abc"
    s[/b/] = s
    assert_equal "aabcc", s
    s = "日本語"
    s[/本/] = "ほん"
    assert_equal "日ほん語", s
  end

  def test_aset_replaces_a_group
    s = "hello"
    s[/h(e)(l)/, 2] = "X"
    assert_equal "heXlo", s
    s = "hello"
    s[/h(e)(l)/, -1] = "X"
    assert_equal "heXlo", s
    s = "hello"
    s[/h(e)(l)/, 1.9] = "X"
    assert_equal "hXllo", s
    s = "hello"
    s[/(?<v>e)/, "v"] = "X"
    s[/(?<v>o)/, :v] = "Y"
    assert_equal "hXllY", s
  end

  def test_aset_raises_without_a_match
    s = "hello"
    assert_raise(IndexError) { s[/z/] = "X" }
    assert_raise(IndexError) { s[/(z)?h/, 1] = "X" }
    assert_raise(IndexError) { s[/h/, 3] = "X" }
    assert_raise(IndexError) { s[/h/, -3] = "X" }
    # a negative number reaches the groups, not the whole match
    assert_raise(IndexError) { s[/(h)/, -2] = "X" }
    assert_raise(IndexError) { s[/h/, -1] = "X" }
    assert_raise(IndexError) { s[/(?<v>e)/, "q"] = "X" }
    assert_raise(TypeError) { s[/h/] = 1 }
    assert_raise(TypeError) { s[/h/] = nil }
    assert_equal "hello", s
  end

  def test_aset_refuses_a_frozen_string
    return if RUBY_ENGINE == "mruby/c"
    s = "abc".freeze
    assert_raise(FrozenError) { s[/b/] = "x" }
  end

  def test_aset_keeps_a_binary_string
    return if RUBY_ENGINE == "mruby/c"
    s = "日本x".b
    s[/x/] = "y"
    assert_equal 7, s.length
    # bytes past 0x7F bring their encoding into an ASCII String
    s = "abc"
    s[/b/] = "日".b
    assert_equal 5, s.length
    s = "日b"
    s[/b/] = "x".b
    assert_equal 2, s.length
    s = "abc".b
    s[/b/] = "日"
    assert_equal 3, s.length
  end

  def test_aset_sets_last_match
    s = "hello"
    s[/(l)/] = "L"
    assert_equal "l", $~[1]
    assert_equal "he", $~.pre_match
  end

  def test_aset_other_forms
    s = "hello"
    s[0] = "J"
    s[1, 2] = "i"
    assert_equal "Jilo", s
  end
end
