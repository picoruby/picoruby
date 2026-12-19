# The expected values come from CRuby 4.0.10.
class ArrayPopTest < Picotest::Test
  def test_without_a_count
    a = [1, 2, 3]
    assert_equal 3, a.pop
    assert_equal [1, 2], a
    assert_nil [].pop
  end

  # IRB's form (irb/input-method.rb)
  def test_count
    a = [1, 2, 3, 4, 5, 6]
    assert_equal [3, 4, 5, 6], a.pop(4)
    assert_equal [1, 2], a
  end

  def test_count_over_the_size
    a = [1, 2]
    assert_equal [1, 2], a.pop(5)
    assert_equal [], a
    assert_equal [], [].pop(1)
  end

  def test_zero
    a = [1, 2, 3]
    assert_equal [], a.pop(0)
    assert_equal [1, 2, 3], a
  end

  def test_to_int
    a = [1, 2, 3]
    assert_equal [3], a.pop(1.9)
    assert_raise(TypeError) { [1].pop("1") }
    assert_raise(TypeError) { [1].pop(nil) }
  end

  def test_errors
    assert_raise(ArgumentError) { [1].pop(-1) }
    assert_raise(ArgumentError) { [1].pop(1, 2) }
    assert_raise(FrozenError) { [1].freeze.pop(0) }
    assert_raise(FrozenError) { [1].freeze.pop }
  end
end
