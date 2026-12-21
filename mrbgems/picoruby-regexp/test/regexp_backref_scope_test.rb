# Where $~ lives on the mruby VM: in the method scope, as in CRuby. A C
# method writes through to the Ruby frame that called it, a block shares
# the scope it was written in, and a method's own matches never reach its
# caller. Every expectation here is CRuby's answer.
#
# mruby/c keeps one $~ for the whole program, so these tests return early
# there.
class RegexpBackrefScopeTest < Picotest::Test
  def setup
    require 'regexp'
  end

  # --- helpers: each is a scope of its own ---

  def match_in_callee
    "zz" =~ /zz/
  end

  def no_match_in_callee
    "zz" =~ /q/
  end

  def read_in_callee
    $~
  end

  def last_match_in_callee
    Regexp.last_match
  end

  def sub_in_callee
    "hello".sub(/l/, "L")
    $~ && $~[0]
  end

  def gsub_block_in_callee
    "a1b2".gsub(/(\d)/) { $1 * 2 }
  end

  def make_matcher
    -> { "leak" =~ /leak/ }
  end

  def run_matcher(pr)
    pr.call
    $~
  end

  def make_reader
    "esc" =~ /(es)c/
    -> { $~ && $~[1] }
  end

  # ActionView::Helpers::Tags::Base#initialize: a match runs only on some
  # inputs, and Regexp.last_match afterwards must be nil on the others
  def indexed_name?(name)
    name = name.dup
    name.sub!(/\[\]$/, "") if name.include?("[]")
    !Regexp.last_match.nil?
  end

  # --- tests ---

  def test_callee_match_does_not_reach_caller
    return if RUBY_ENGINE == "mruby/c"
    "own" =~ /(ow)n/
    match_in_callee
    assert_equal "own", $~[0]
    assert_equal "ow", $1
    assert_equal "own", $&
  end

  def test_callee_miss_does_not_clear_caller
    return if RUBY_ENGINE == "mruby/c"
    "own" =~ /own/
    no_match_in_callee
    assert_equal "own", $~[0]
  end

  def test_callee_starts_with_nil
    return if RUBY_ENGINE == "mruby/c"
    "own" =~ /own/
    assert_nil read_in_callee
    assert_nil last_match_in_callee
  end

  def test_caller_without_match_reads_nil
    return if RUBY_ENGINE == "mruby/c"
    match_in_callee
    assert_nil $~
    assert_nil $1
    assert_nil Regexp.last_match
  end

  def test_c_method_writes_the_calling_frame
    return if RUBY_ENGINE == "mruby/c"
    assert_equal "l", sub_in_callee
    "x,y".split(/,/)
    assert_nil $~
    "hello".sub(/(l+)/, "L")
    assert_equal "ll", $1
    "hello".gsub(/l/, "L")
    assert_equal 3, $~.begin(0)
    "hello".gsub(/l/, "l" => "L")
    assert_equal 3, $~.begin(0)
    "abc".scan(/./)
    assert_equal "c", $~[0]
    "abc".start_with?(/a(b)/)
    assert_equal "b", $1
    s = "hello"
    s.slice!(/l(l)/)
    assert_equal "l", $1
    :abc =~ /b/
    assert_equal "b", $&
    :abc.match(/(c)/)
    assert_equal "c", $1
  end

  def test_block_shares_the_method_scope
    return if RUBY_ENGINE == "mruby/c"
    "before" =~ /before/
    [1].each { "inner" =~ /inner/ }
    assert_equal "inner", $~[0]
    assert_equal "a11b22", gsub_block_in_callee
    r = []
    "a1b2".gsub(/(\d)/) { r << $1; "" }
    assert_equal ["1", "2"], r
    assert_equal "2", $~[0]
    r = []
    "a1b2".scan(/\d/) { r << $& }
    assert_equal ["1", "2"], r
    assert_equal "2", $~[0]
  end

  def test_lambda_writes_its_own_scope
    return if RUBY_ENGINE == "mruby/c"
    pr = make_matcher
    assert_nil run_matcher(pr)
    assert_nil $~
  end

  def test_lambda_reads_its_own_scope_after_return
    return if RUBY_ENGINE == "mruby/c"
    "here" =~ /here/
    rd = make_reader
    assert_equal "es", rd.call
    assert_equal "here", $~[0]
  end

  def test_assignment
    return if RUBY_ENGINE == "mruby/c"
    md = "abc".match(/b/)
    "xyz" =~ /y/
    $~ = md
    assert_equal "b", $&
    $~ = nil
    assert_nil $~
    assert_nil $1
    assert_raise(TypeError) { $~ = "abc" }
  end

  def test_last_match_reads_the_calling_frame
    return if RUBY_ENGINE == "mruby/c"
    "xy" =~ /(y)/
    assert_equal "y", Regexp.last_match(1)
    assert_equal "xy", Regexp.last_match.string
    "xy" =~ /q/
    assert_nil Regexp.last_match
    assert_nil Regexp.last_match(1)
  end

  def test_match_only_when_the_input_asks
    return if RUBY_ENGINE == "mruby/c"
    "post[]" =~ /post/
    assert_true indexed_name?("post[]")
    assert_false indexed_name?("post")
    assert_equal "post", $~[0]
  end
end
