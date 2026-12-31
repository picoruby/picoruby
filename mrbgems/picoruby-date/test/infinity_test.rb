class DateInfinityTest < Picotest::Test
  def test_the_sign_is_all_that_counts
    assert_equal([1, 1, nil, -1], [Date::Infinity.new, Date::Infinity.new(5), Date::Infinity.new(0), Date::Infinity.new(-3)].map { |i| i.infinite? })
    assert_equal(false, Date::Infinity.new.finite?)
    assert_equal(false, Date::Infinity.new.zero?)
    assert_equal([false, true], [Date::Infinity.new.nan?, Date::Infinity.new(0).nan?])
  end

  def test_signs
    i = Date::Infinity.new
    assert_equal([-1, 1, 1], [(-i).infinite?, (+i).infinite?, (-i).abs.infinite?])
    assert_equal([Float::INFINITY, -Float::INFINITY, 0], [i.to_f, (-i).to_f, Date::Infinity.new(0).to_f])
  end

  def test_comparison
    i = Date::Infinity.new
    assert_equal([0, 1, -1], [i <=> Date::Infinity.new, i <=> -i, -i <=> i])
    assert_equal([1, -1, 1], [i <=> 1, -i <=> 1, i <=> 1.5])
    assert_nil(i <=> "a")
    assert_nil(i <=> nil)
    assert_true(i == Date::Infinity.new)
    assert_true(i > 5)
  end

  def test_comparison_with_a_float_infinity
    i = Date::Infinity.new
    f = Float::INFINITY
    assert_equal([0, 1, 0, -1], [i <=> f, i <=> -f, -i <=> -f, -i <=> f])
    assert_equal([-1, 1], [Date::Infinity.new(0) <=> f, Date::Infinity.new(0) <=> -f])
  end

  class Coerced
    def initialize(n)
      @n = n
    end

    def coerce(other)
      [other.to_f, @n]
    end
  end

  def test_comparison_through_coerce
    i = Date::Infinity.new
    assert_equal([1, -1], [i <=> Coerced.new(42.0), -i <=> Coerced.new(42.0)])
    assert_true(i > Coerced.new(42.0))
    assert_nil(i <=> Object.new)
  end

  def test_coerce
    i = Date::Infinity.new
    assert_equal([[-1, 1], [1, -1]], [i.coerce(1), (-i).coerce(1)])
    assert_raise(ArgumentError) { i.coerce("a") }
  end

  def test_against_dates
    i = Date::Infinity.new
    d = Date.new(2020, 1, 1)
    assert_equal(-1, d <=> i)
    assert_equal(1, d <=> -i)
    assert_equal(-1, DateTime.new(2020, 1, 1) <=> i)
    assert_true((d..i) === (Date.new(2021, 1, 1)))
    assert_equal(false, (d..i) === (Date.new(2019, 1, 1)))
    assert_equal(Range, (DateTime::Infinity.new..DateTime::Infinity.new).class)
  end

  def test_the_class
    assert_equal("Date::Infinity", Date::Infinity.to_s)
    assert_equal(Numeric, Date::Infinity.superclass)
  end
end
