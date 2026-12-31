class RegexpValuesAtTest < Picotest::Test
  def setup
    require 'regexp'
  end

  def test_values_at_with_group_numbers
    m = /(a)(b)(z)?/.match("abcd")
    assert_equal ["ab", "a", nil, "b", nil, nil], m.values_at(0, 1, 3, -2, 9, -9)
    assert_equal [], m.values_at
    assert_equal ["a", "b"], m.values_at(1.0, 2.9)
  end

  def test_values_at_with_group_names
    m = /(?<x>a)(?<y>b)?/.match("ac")
    assert_equal ["a", "a", nil], m.values_at(:x, "x", :y)
    assert_raise(IndexError) { m.values_at(:nope) }
  end

  def test_values_at_with_ranges
    m = /(a)(b)(z)?/.match("abcd")
    assert_equal ["a", "b"], m.values_at(1..2)
    assert_equal ["ab", "a", "ab"], m.values_at(0...2, 0)
    assert_equal ["b", nil], m.values_at(-2..-1)
    assert_equal ["b", nil], m.values_at(2..)
    # past the last group, nil for each
    assert_equal ["b", nil, nil, nil, nil], m.values_at(2..6)
    assert_equal [nil, nil], m.values_at(9..10)
    assert_equal [], m.values_at(2..1)
    # a Float is cut to an Integer
    assert_equal ["a", "b"], m.values_at(1..2.8)
    assert_equal ["a", "b"], m.values_at(1.5..2)
    assert_equal ["ab"], m.values_at(0...1.5)
    assert_raise(RangeError) { m.values_at(-9..1) }
    # first and last of a Range of Strings crash mruby/c
    return if RUBY_ENGINE == "mruby/c"
    assert_raise(TypeError) { m.values_at("1".."2") }
    assert_raise(TypeError) { m.values_at(false..nil) }
    message = begin
      m.values_at(nil.."2")
    rescue TypeError => e
      e.message
    end
    assert_equal "no implicit conversion of String into Integer", message
  end
end
