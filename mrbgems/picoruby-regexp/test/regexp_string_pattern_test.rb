# sub and gsub with a String pattern and a String replacement. On the
# mruby VM such a call finds the pattern by a byte search, with no Regexp
# (sub_literal in src/mruby/regexp.c), where the result is the same as
# the Regexp path's. Every expectation here is CRuby's answer.
class RegexpStringPatternTest < Picotest::Test
  def setup
    require 'regexp'
  end

  def test_results
    assert_equal "a&amp;b&amp;c", "a&b&c".gsub("&", "&amp;")
    assert_equal "a&amp;b&c", "a&b&c".sub("&", "&amp;")
    assert_equal "bb", "aaaa".gsub("aa", "b")
    assert_equal "", "abc".gsub("abc", "")
    assert_equal "xいxう", "あいあう".gsub("あ", "x")
    assert_equal "日本!語!", "日本&語&".gsub("&", "!")
  end

  def test_no_match_answers_a_copy
    s = "abc"
    r = s.gsub("z", "y")
    assert_equal "abc", r
    assert_false r.object_id == s.object_id
  end

  def test_bang
    s = "a-b-c"
    assert_equal "a+b+c", s.gsub!("-", "+")
    assert_equal "a+b+c", s
    assert_nil "abc".dup.sub!("z", "y")
  end

  # the forms that the byte search leaves to the Regexp path
  def test_forms_of_the_regexp_path
    assert_equal "-a-b-c-", "abc".gsub("", "-")
    assert_equal "a..b", "a.b".gsub(".", "\\0\\0")
    assert_equal "a+b", "a-b".gsub("-", { "-" => "+" })
    assert_equal "a--b", "a-b".gsub("-") { |m| m * 2 }
  end

  # mruby/c has no binary String
  def test_binary_takes_the_regexp_path
    return if RUBY_ENGINE == "mruby/c"
    assert_equal "axb", "a\xFFb".b.gsub("\xFF".b, "x")
  end

  # A pattern of broken UTF-8 takes the Regexp path too, so that a byte
  # search does not match in a character. CRuby raises RegexpError here;
  # the Regexp path finds no match.
  def test_broken_utf8_takes_the_regexp_path
    return if RUBY_ENGINE == "mruby/c"
    s = "\u00E9"
    pattern = s.byteslice(1, 1)
    assert_equal [0xC3, 0xA9], s.sub(pattern, "x").bytes
    assert_equal [0xC3, 0xA9], s.gsub(pattern, "x").bytes
  end

  def test_last_match
    return if RUBY_ENGINE == "mruby/c"
    "あいあう".gsub("あ", "x")
    assert_equal "あ", $~[0]
    assert_equal 2, $~.begin(0)
    assert_equal "あい", $~.pre_match
    assert_equal "う", $~.post_match
    "abc".gsub("z", "y")
    assert_nil $~
  end

  def test_last_match_regexp
    return if RUBY_ENGINE == "mruby/c"
    pattern = "a.b".dup
    "xa.by".sub(pattern, "-")
    md = $~
    pattern << "c"
    assert_equal Regexp, md.regexp.class
    assert_equal "a\\.b", md.regexp.source
    assert_equal "a\\.b", md.dup.regexp.source
    assert_raise(IndexError) { md[:name] }
  end

  # A pattern longer than the engine takes (2045 bytes) still substitutes.
  # Its MatchData answers names with no Regexp; only regexp raises.
  def test_last_match_long_pattern
    return if RUBY_ENGINE == "mruby/c"
    s = "a" * 3000
    assert_equal "x", s.sub(s, "x")
    md = $~
    assert_equal [], md.names
    assert_equal({}, md.named_captures)
    assert_raise(IndexError) { md[:name] }
    assert_equal s, md[0]
    assert_raise(RegexpError) { md.regexp }
  end

  def test_last_match_regexp_frozen
    return if RUBY_ENGINE == "mruby/c"
    "xa.by".sub("a.b", "-")
    md = $~
    md.freeze
    assert_equal "a\\.b", md.regexp.source
    assert_equal "a\\.b", md.regexp.source
    assert_raise(IndexError) { md[:name] }
  end
end
