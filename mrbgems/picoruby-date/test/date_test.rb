# The expected values are CRuby's (date 3.x)
class DateTest < Picotest::Test
  def test_civil_readers
    d = Date.new(2024, 1, 31)
    assert_equal([2460341, 60340, 31, 3, 3, 5, 2024, true],
                 [d.jd, d.mjd, d.yday, d.wday, d.cwday, d.cweek, d.cwyear, d.leap?])
  end

  # Proleptic Gregorian: CRuby's values with Date::GREGORIAN as the start
  def test_years_at_and_before_zero
    assert_equal(1720754, Date.new(-1, 3, 1).jd)
    assert_equal("0000-02-29", Date.new(0, 2, 29).to_s)
    assert_equal("-4713-11-24", Date.jd(0).to_s)
  end

  def test_negative_years_both_ways
    [[-2, 3, 1, 1720389], [-401, 3, 1, 1574657], [-400, 1, 1, 1574963],
     [-1, 1, 1, 1720695], [-100000, 6, 15, -34803024]].each do |y, m, d, jd|
      assert_equal(jd, Date.new(y, m, d).jd)
      back = Date.jd(jd)
      assert_equal([y, m, d], [back.year, back.mon, back.mday])
    end
  end

  def test_other_constructors
    assert_equal("2024-02-29", Date.ordinal(2024, 60).to_s)
    assert_equal("2024-01-01", Date.commercial(2024, 1, 1).to_s)
    assert_equal("2024-12-31", Date.new(2024, -1, -1).to_s)
  end

  def test_invalid_dates
    assert_false(Date.valid_date?(2023, 2, 29))
    assert_raise(Date::Error) { Date.new(2023, 2, 29) }
    assert_true(Date::Error.new.is_a?(ArgumentError))
  end

  def test_today_is_the_date_of_time_now
    t = Time.now
    d = Date.today
    assert_equal([t.year, t.mon, t.mday], [d.year, d.mon, d.mday])
  end

  def test_time_of_day_is_private_as_in_cruby
    d = Date.new(2024, 1, 31)
    assert_false(d.respond_to?(:hour))
    assert_true(d.respond_to?(:hour, true))
    assert_false(d.respond_to?(:to_i))
    assert_equal("1706659200 000000000 +0000 +00:00 00", d.strftime("%s %N %z %Z %H"))
  end

  def test_month_arithmetic_at_month_ends
    d = Date.new(2024, 1, 31)
    assert_equal("2024-02-29", (d >> 1).to_s)
    assert_equal("2023-02-28", (Date.new(2023, 1, 31) >> 1).to_s)
    assert_equal("2023-11-30", (d << 2).to_s)
    assert_equal("2024-03-01", (d + 30).to_s)
  end

  def test_date_minus_date_is_a_rational
    r = Date.new(2024, 1, 31) - Date.new(2024, 1, 1)
    assert_equal(Rational(30, 1), r)
    assert_true(r.is_a?(Rational))
  end

  def test_equality_and_hash
    a = Date.new(2024, 1, 1)
    assert_true(a.eql?(Date.new(2024, 1, 1)))
    assert_equal(1, { a => 1 }[Date.new(2024, 1, 1)])
    assert_equal(-1, a <=> Date.new(2024, 1, 2))
  end

  def test_step_upto_downto
    days = []
    Date.new(2024, 1, 30).upto(Date.new(2024, 2, 1)) { |d| days << d.to_s }
    assert_equal(["2024-01-30", "2024-01-31", "2024-02-01"], days)
    days = []
    Date.new(2024, 2, 1).downto(Date.new(2024, 1, 31)) { |d| days << d.to_s }
    assert_equal(["2024-02-01", "2024-01-31"], days)
    days = []
    Date.new(2024, 1, 1).step(Date.new(2024, 1, 10), 4) { |d| days << d.to_s }
    assert_equal(["2024-01-01", "2024-01-05", "2024-01-09"], days)
    assert_equal(3, Date.new(2024, 1, 1).upto(Date.new(2024, 1, 3)).to_a.size)
  end

  # A Date keeps a fraction of a day added to it, as CRuby's does
  def test_plus_a_fraction_of_a_day
    x = Date.new(2024, 1, 1) + Rational(1, 2)
    assert_true(x.instance_of?(Date))
    assert_equal("2024-01-01", x.to_s)
    assert_equal(2460311, x.jd)
    assert_equal(Rational(1, 2), x.day_fraction)
    assert_equal("2024-01-02", (x + Rational(1, 2)).to_s)
    assert_false(x == Date.new(2024, 1, 1))
    y = Date.new(2024, 1, 1) - Rational(1, 2)
    assert_equal([2460310, Rational(1, 2)], [y.jd, y.day_fraction])
    assert_equal(Rational(3, 4), (Date.new(2024, 1, 1) + 0.75).day_fraction)
  end

  def test_formats
    d = Date.new(2024, 1, 31)
    assert_equal("2024-01-31 Wed Jan 031 04 05", d.strftime("%Y-%m-%d %a %b %j %U %W"))
    assert_equal("#<Date: 2024-01-31 ((2460341j,0s,0n),+0s,2299161j)>", d.inspect)
    assert_equal("2024-01-31", d.iso8601)
    assert_equal("Wed, 31 Jan 2024 00:00:00 +0000", d.rfc2822)
    assert_equal("Wed, 31 Jan 2024 00:00:00 GMT", d.httpdate)
    assert_equal("R06.01.31", d.jisx0301)
  end

  def test_inspect_with_a_fraction
    assert_equal("#<Date: 2024-01-01 ((2460311j,43200s,0n),+0s,2299161j)>",
                 (Date.new(2024, 1, 1) + Rational(1, 2)).inspect)
  end

  def test_time_to_date
    assert_equal("2024-01-15", Time.utc(2024, 1, 15, 10, 20, 30).to_date.to_s)
  end

  def test_jisx0301_eras
    assert_equal("1872-12-31", Date.new(1872, 12, 31).jisx0301)
    assert_equal("M06.01.01", Date.new(1873, 1, 1).jisx0301)
    assert_equal("M45.07.29", Date.new(1912, 7, 29).jisx0301)
    assert_equal("T01.07.30", Date.new(1912, 7, 30).jisx0301)
    assert_equal("S01.12.25", Date.new(1926, 12, 25).jisx0301)
    assert_equal("S64.01.07", Date.new(1989, 1, 7).jisx0301)
    assert_equal("H01.01.08", Date.new(1989, 1, 8).jisx0301)
    assert_equal("H31.04.30", Date.new(2019, 4, 30).jisx0301)
    assert_equal("R01.05.01", Date.new(2019, 5, 1).jisx0301)
  end

  def test_conversions
    d = Date.new(2024, 1, 31)
    assert_true(d.to_date.equal?(d))
    t = d.to_time
    assert_equal([2024, 1, 31, 0, 0, 0], [t.year, t.mon, t.mday, t.hour, t.min, t.sec])
    assert_equal("Wed Jan 31 00:00:00 2024", d.asctime)
    assert_equal("2024-01-31T00:00:00+00:00", d.rfc3339)
    assert_false(d.infinite?)
  end

  def test_deconstruct_keys
    d = Date.new(2024, 1, 31)
    assert_equal({year: 2024, wday: 3}, d.deconstruct_keys([:year, :wday]))
    assert_equal({year: 2024, month: 1, day: 31, yday: 31, wday: 3}, d.deconstruct_keys(nil))
  end

  def test_start_is_a_float
    assert_equal(2299161.0, Date.new(2024, 1, 1).start)
    assert_true(Date.new(2024, 1, 1).start.is_a?(Float))
  end

  # mruby's Float#to_r is exact, with a denominator near 2**55; a Float is
  # taken to the nanosecond
  def test_plus_a_float
    assert_equal("#<Date: 2024-01-01 ((2460311j,8640s,0n),+0s,2299161j)>", (Date.new(2024, 1, 1) + 0.1).inspect)
  end

  def test_ordinal_from_the_end
    assert_equal("2023-12-31", Date.ordinal(2023, -1).to_s)
    assert_raise(Date::Error) { Date.ordinal(2023, -400) }
  end

  # Date.new drops a fraction of a day, the others keep it
  def test_numeric_arguments
    assert_equal("2024-01-15", Date.new(2024, 1, 15.0).to_s)
    assert_equal("#<Date: 2024-01-15 ((2460325j,0s,0n),+0s,2299161j)>", Date.new(2024, 1, 15.5).inspect)
    assert_equal("#<Date: 2024-01-15 ((2460325j,43200s,0n),+0s,2299161j)>", Date.jd(2460325.5).inspect)
    assert_equal("#<Date: 2024-02-29 ((2460370j,43200s,0n),+0s,2299161j)>", Date.ordinal(2024, 60.5).inspect)
    assert_equal("#<Date: 2024-01-15 ((2460325j,43200s,0n),+0s,2299161j)>", Date.commercial(2024, 3, 1.5).inspect)
  end

  def test_arguments_that_are_not_numeric
    assert_raise(TypeError) { Date.new("2024", 1, 1) }
    assert_raise(TypeError) { Date.new(2024, 1, nil) }
    assert_raise(TypeError) { Date.jd("1") }
    assert_raise(TypeError) { Date.ordinal(2024, nil) }
    assert_raise(TypeError) { Date.commercial(2024, nil, 1) }
    d = Date.new(2024, 1, 31)
    assert_raise(TypeError) { d + nil }
    assert_raise(TypeError) { d >> "1" }
    assert_raise(TypeError) { d << nil }
    assert_raise(TypeError) { d.deconstruct_keys(1) }
  end

  def test_valid
    assert_equal([true, false, false], [Date.valid_jd?(1.5), Date.valid_jd?(nil), Date.valid_jd?("1")])
    assert_equal([true, false], [Date.valid_civil?(2024, 1, 15.5), Date.valid_civil?(2024, 1, nil)])
    assert_equal([true, false], [Date.valid_ordinal?(2024, -366), Date.valid_ordinal?(2024, nil)])
    assert_equal([true, false], [Date.valid_commercial?(2020, 53, 1), Date.valid_commercial?(2024, nil, 1)])
  end

  def test_the_time_of_a_fraction_of_a_day
    d = Date.new(2024, 1, 31) + Rational(1, 2)
    assert_equal("2024-01-31T12:00:00+00:00", d.rfc3339)
    assert_equal("Wed Jan 31 12:00:00 2024", d.asctime)
    assert_equal("Wed, 31 Jan 2024 12:00:00 GMT", d.httpdate)
    assert_equal("12:00:00.500 1706702400", (d + Rational(1, 172800)).strftime("%T.%L %s"))
  end

  def test_negative_year_format
    assert_equal("-0005-01-02", Date.new(-5, 1, 2).to_s)
    assert_equal("-12345-01-02", Date.new(-12345, 1, 2).to_s)
  end

  # Only new calls the initialize of a subclass
  def test_subclass
    c = Class.new(Date) do
      attr_reader :x
      def initialize(*args)
        super
        @x = 1
      end
    end
    d = c.new(2024, 1, 31)
    assert_equal([1, "2024-01-31"], [d.x, d.to_s])
    assert_equal([nil, nil], [c.civil(2024, 1, 1).x, d.succ.x])
    assert_equal([c, c], [d.succ.class, (d >> 1).class])
  end

  def test_a_fraction_of_a_month_is_floored
    d = Date.new(2024, 1, 31)
    assert_equal(["2024-02-29", "2023-11-30"], [(d >> 1.5).to_s, (d >> -1.5).to_s])
    assert_equal("2025-07-31", d.next_year(1.5).to_s)
  end

  def test_equality_with_a_number
    d = Date.new(2024, 1, 31)
    assert_true(d == d.ajd)
    assert_false(d == 1)
    assert_false(d == nil)
  end

  def test_step_of_zero_goes_on
    n = 0
    Date.new(2024, 1, 1).step(Date.new(2024, 1, 2), 0) do
      n += 1
      break if n == 3
    end
    assert_equal(3, n)
  end

  # The cross products of these fractions are past a 64-bit Integer
  def test_a_fraction_with_a_large_denominator
    d = Date.new(2024, 1, 15)
    a = d + Rational(1, 86400000000)
    b = d + Rational(2, 86400000000)
    assert_equal(Rational(212572036800000001, 86400000000), a.ajd)
    assert_equal(Rational(86400000001, 86400000000), a - Date.new(2024, 1, 14))
    assert_equal(-1, a <=> b)
    assert_true(a + Rational(1, 86400000000) == b)
    assert_equal("#<Date: 2024-01-16 ((2460326j,0s,0n),+0s,2299161j)>", (a + Rational(86399999999, 86400000000)).inspect)
  end

  def test_frozen
    d = Date.new(2005, 2, 21).freeze
    assert_equal([2005, 2, 21, 52], [d.year, d.mon, d.mday, d.yday])
    assert_equal("2005-02-21", d.to_s)
    assert_equal(Date.new(2005, 3, 21), d.next_month)
    assert_equal(true, d.frozen?)
  end
end
