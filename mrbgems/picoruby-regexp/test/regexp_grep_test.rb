# $~ in the block of Enumerable#grep and of match, as in CRuby
class RegexpGrepTest < Picotest::Test
  def setup
    require 'regexp'
  end

  def skip?
    RUBY_ENGINE == "mruby/c"   # its $~ is one global, and it has no Enumerable#grep
  end

  def test_grep_block_sees_each_match
    return if skip?
    r = []
    ["a1", "b2", "c"].grep(/(\w)(\d)/) { r << [$1, $2, $~[0]] }
    assert_equal [["a", "1", "a1"], ["b", "2", "b2"]], r
    assert_equal ["a", "b"], ["a1", "b2"].grep(/(\w)\d/) { $1 }
  end

  def test_grep_symbols
    return if skip?
    assert_equal [:ab, :cd], [:ab=, :cd=, :ef].grep(/\A(\w+)=\z/) { $1.to_sym }
  end

  def test_grep_enumerator_and_hash
    return if skip?
    assert_equal ["a", "b"], ["a1", "b2"].each.grep(/(\w)\d/) { $1 }
    assert_equal 2, { "a" => 1, "b" => 2 }.keys.grep(/(\w)/) { $1 }.size
  end

  def test_grep_leaves_the_last_match
    return if skip?
    ["c", "a1"].grep(/(\w)\d/) { }
    assert_equal "a", $1
    ["a1", "c"].grep(/(\w)\d/) { }
    assert_nil $~
  end

  # without a block, the caller keeps the match it had
  def test_grep_without_a_block_leaves_the_last_match_alone
    return if skip?
    "old" =~ /(old)/
    assert_equal ["new"], ["new", "x"].grep(/(new)/)
    assert_equal "old", $1
    assert_equal [], ["x"].grep(/(new)/)
    assert_equal "old", $1
  end

  # what is no String does not match, and $~ says so
  def test_no_string_clears_the_last_match
    return if skip?
    ["a1", 7].grep(/(a)1/) { }
    assert_nil $~
    "a" =~ /(a)/
    assert_false(/(a)/ === 7)
    assert_nil $~
    "a" =~ /(a)/
    assert_nil(/(a)/.match(nil))
    assert_nil $~
    "a" =~ /(a)/
    assert_nil(/(a)/ =~ nil)
    assert_nil $~
  end

  # a match in the block is the block's, and the next element's follows it
  def test_match_in_the_grep_block
    return if skip?
    r = []
    ["a1", "b2"].grep(/(\w)(\d)/) { |s| r << $1; s =~ /(\d)/; r << $1 }
    assert_equal ["a", "1", "b", "2"], r
  end

  def test_grep_otherwise_as_before
    return if skip?
    assert_equal ["a1"], ["a1", "c"].grep(/\d/)
    assert_equal [2, 3], [1, 2, 3, "x"].grep(2..3)
    assert_equal [4, 6], [1, 2, 3].grep(2..3) { |x| x * 2 }
    assert_equal ["x"], [1, "x"].grep(String)
    assert_raise(ArgumentError) { [1].grep }
    assert_raise(ArgumentError) { [1].grep(1, 2) }
    assert_equal :out, ["a1", "b2"].grep(/\d/) { break :out }
  end

  # no C frame is between the block and its caller
  def test_fiber_and_task_in_the_grep_block
    return if skip?
    if Object.const_defined?(:Fiber)
      f = Fiber.new { ["a1", "b2"].grep(/(\w)\d/) { Fiber.yield $1; $1 } }
      assert_equal ["a", "b", ["a", "b"]], [f.resume, f.resume, f.resume]
      list = Object.new
      def list.each
        yield Fiber.yield(1)
        yield Fiber.yield(2)
      end
      list.extend(Enumerable)
      f = Fiber.new { list.grep(/\d/) }
      assert_equal [1, 2, ["a1"]], [f.resume, f.resume("a1"), f.resume("b")]
    end
  end

  def test_match_with_a_block
    return if skip?
    assert_equal "A", /(\w)\d/.match("a1") { |m| m[1].upcase }
    assert_equal "a", "a1".match(/(\w)\d/) { $1 }
    assert_equal "1", :a1.match(/\w(\d)/) { |m| m[1] }
    assert_equal "2", /(\d)/.match("1a2", 1) { $1 }
    called = false
    assert_nil(/x/.match("a") { called = true })
    assert_nil("a".match(/x/) { called = true })
    assert_nil(/x/.match(nil) { called = true })
    assert_false called
    assert_equal :out, "a".match(/a/) { break :out }
    assert_equal "a", "a1".match(/\w/, &:to_s)
    assert_equal self.object_id, "a".match(/a/) { self.object_id }
  end

  unless RUBY_ENGINE == "mruby/c"
    class OwnHelpers < String
      def __sub_loop(*) = :own
      def __scan_loop(*) = :own
    end

    class OwnGrep
      include Enumerable
      def each = yield("a1")
      def __grep(*) = :own
    end
  end

  # a class may have methods of these names for a purpose of its own
  def test_helpers_are_not_looked_up_in_the_receiver
    return if skip?
    assert_equal ["a"], OwnGrep.new.grep(/(\w)\d/) { $1 }
    assert_equal ["a1"], OwnGrep.new.grep(/\d/)
    s = OwnHelpers.new("a1")
    assert_equal "A1", s.sub(/[a-z]/) { |m| m.upcase }
    assert_equal "b1", s.gsub(/[a-z]/, "a" => "b")
    r = []
    s.scan(/\w/) { |m| r << m }
    assert_equal ["a", "1"], r
  end
end
