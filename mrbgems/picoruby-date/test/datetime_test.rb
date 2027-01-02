# The expected values are CRuby's (date 3.x)
class DateTimeTest < Picotest::Test
  def test_offset_across_midnight
    t = DateTime.new(2024, 1, 15, 23, 30, 0, "+09:00")
    assert_equal("2024-01-15T23:30:00+09:00", t.to_s)
    assert_equal(Rational(3, 8), t.offset)
    assert_equal("2024-01-15T14:30:00+00:00", t.new_offset(0).to_s)
    assert_equal("2024-01-16T00:30:00+09:00", (t + Rational(1, 24)).to_s)
    assert_equal([2460325, Rational(118095605, 48)], [t.jd, t.ajd])
  end

  def test_fractions_and_formats
    assert_equal(Rational(1, 2), DateTime.new(2024, 1, 15, 10, 20, Rational(61, 2)).sec_fraction)
    t = DateTime.new(2024, 1, 15, 23, 30, 0, "+09:00")
    assert_equal("23:30 +0900", t.strftime("%H:%M %z"))
    assert_equal("2024-01-15", t.to_date.to_s)
  end

  def test_date_and_datetime_compare
    assert_true(Date.new(2024, 1, 1) == DateTime.new(2024, 1, 1))
    assert_true(Date.new(2024, 1, 1) === DateTime.new(2024, 1, 1, 12))
  end

  def test_time_to_datetime
    assert_equal("2024-01-15T10:20:30+00:00", Time.utc(2024, 1, 15, 10, 20, 30).to_datetime.to_s)
  end

  def test_readers_as_in_cruby
    t = DateTime.new(2024, 1, 15, 10, 20, 30, "+09:00")
    assert_equal([10, 20, 30, 20, 30], [t.hour, t.min, t.sec, t.minute, t.second])
    assert_equal("+09:00", t.zone)
    assert_false(t.respond_to?(:to_i))
    assert_false(t.respond_to?(:utc_offset))
    assert_equal("1705281630 +0900", t.strftime("%s %z"))
  end

  def test_jisx0301
    dt = DateTime.new(2024, 1, 15, 23, 30, Rational(31, 2), "-05:00")
    assert_equal("R06.01.15T23:30:15-05:00", dt.jisx0301)
    assert_equal("R06.01.15T23:30:15.500-05:00", dt.jisx0301(3))
    assert_equal("1872-12-31T01:02:03+00:00", DateTime.new(1872, 12, 31, 1, 2, 3).jisx0301)
    assert_equal("1872-12-31T01:02:03.00+00:00", DateTime.new(1872, 12, 31, 1, 2, 3).jisx0301(2))
    assert_equal("H01.01.08T00:00:00+09:00", DateTime.new(1989, 1, 8, 0, 0, 0, "+09:00").jisx0301)
  end

  def test_floats
    assert_equal("2024-01-15T02:24:00+00:00", (DateTime.new(2024, 1, 15) + 0.1).to_s)
    t = DateTime.new(2024, 1, 15, 10, 20, 30.1)
    assert_equal(Rational(2125720740301, 864000), t.ajd)
    assert_equal(Rational(1, 10), t.sec_fraction)
    assert_equal("2024-01-16T00:00:00+09:00",
                 (DateTime.new(2024, 1, 15, 23, 59, 59.999, "+09:00") + Rational(1, 86400000)).to_s)
  end

  # The cross products of a fraction of a second over a day are past a
  # 64-bit Integer
  def test_a_fraction_of_a_second
    t = DateTime.new(2024, 1, 15, 10, 20, Rational(30123456, 1000000), "+09:00")
    u = DateTime.new(2024, 1, 14, 23, 0, Rational(1, 1000000))
    assert_equal(Rational(369048683385631, 150000000), t.ajd)
    assert_equal(Rational(64635631, 150000000), t.day_fraction)
    assert_equal(Rational(1686024691, 17280000000), t - u)
    assert_equal(Rational(141614369, 150000000), Date.new(2024, 1, 16) - t)
    assert_equal(1, t <=> u)
    assert_equal(Rational(123457, 1000000), (t + Rational(1, 86400000000)).sec_fraction)
    assert_equal(Rational(1929, 15625), (t + Rational(1, 3)).sec_fraction)
    assert_equal(123456, t.__send__(:usec))
    assert_equal(1, {t => 1}[DateTime.new(2024, 1, 15, 10, 20, Rational(30123456, 1000000), "+09:00")])
  end

  # 3:00 at +09:00 is the day before in UTC
  def test_the_day_is_the_one_at_the_offset
    t = DateTime.new(2026, 1, 12, 3, 0, 0, "+09:00")
    assert_equal([3, 2026, 61052, 161893, 12, 1], [t.cweek, t.cwyear, t.mjd, t.ld, t.yday, t.wday])
  end

  # only the last argument may have a fraction
  def test_fractions_of_the_arguments
    assert_equal("2024-01-15T10:20:30.500+00:00", DateTime.jd(2460325, 10, 20, Rational(61, 2)).iso8601(3))
    assert_equal("2024-01-15T12:00:00+00:00", DateTime.jd(2460325.5).to_s)
    assert_equal("2024-01-01T10:30:00+00:00", DateTime.new(2024, 1, 1, 10.5).to_s)
    assert_equal("2024-01-01T10:20:30+00:00", DateTime.new(2024, 1, 1, 10, Rational(41, 2)).to_s)
    assert_equal("2024-01-01T12:00:00+00:00", DateTime.new(2024, 1, 1.5).to_s)
    assert_equal("2024-01-01T10:21:00.000000000+00:00", DateTime.new(2024, 1, 1, 10, 20, 59.9999999999).iso8601(9))
    assert_raise(Date::Error, "invalid fraction") { DateTime.new(2024, 1, 1, 10.5, 0) }
    assert_raise(TypeError) { DateTime.new(2024, 1, 1, nil) }
  end

  def test_the_range_of_the_time
    assert_equal("2024-01-16T00:00:00+00:00", DateTime.new(2024, 1, 15, 24).to_s)
    assert_equal("2024-01-15T23:59:59+00:00", DateTime.new(2024, 1, 15, -1, -1, -1).to_s)
    assert_equal("2024-01-15T23:00:00+00:00", DateTime.jd(2460325, -1).to_s)
    assert_raise(Date::Error) { DateTime.new(2024, 1, 15, 24, 30, 0) }
    assert_raise(Date::Error) { DateTime.new(2024, 1, 15, -25, 0, 0) }
    assert_raise(Date::Error) { DateTime.new(2024, 1, 1, 0, -61, 0) }
    assert_raise(Date::Error) { DateTime.new(2024, 1, 15, 10, 20, 60) }
    assert_raise(Date::Error) { DateTime.jd(2460325, 25) }
    assert_equal("2024-01-15T10:20:59+00:00", DateTime.parse("2024-01-15T10:20:60Z").to_s)
  end

  # a number is a part of a day; an offset that is none, or past a day, is 0
  def test_offsets
    [["+00:00", 32400], ["+09:00", Rational(3, 8)], ["+09:00", 0.375], ["+09:00", "+9"], ["+09:00", "JST"],
     ["+00:00", "foo"], ["+00:00", "+25:00"]].each do |zone, of|
      assert_equal(zone, DateTime.new(2024, 1, 1, 0, 0, 0, of).zone)
    end
    assert_raise(TypeError) { DateTime.new(2024, 1, 1, 0, 0, 0, nil) }
  end

  def test_strptime_seconds
    assert_equal("2023-11-15T07:13:20+09:00", DateTime.strptime("1700000000 +0900", "%s %z").to_s)
    assert_equal("2023-11-14T22:13:20.123+00:00", DateTime.strptime("1700000000123", "%Q").iso8601(3))
  end

  def test_one_format_alone
    assert_equal("2024-01-15T10:20:30+09:00", DateTime.iso8601("2024-W03-1T10:20:30+09:00").to_s)
    assert_raise(Date::Error) { DateTime.iso8601("Jan 15, 2024") }
    assert_raise(Date::Error) { DateTime.rfc3339("2024-01-15") }
  end

  def test_results_keep_the_subclass
    c = Class.new(DateTime)
    t = c.new(2024, 1, 31)
    assert_equal([c, c, c], [t.next_day.class, (t >> 1).class, t.new_offset(0).class])
    assert_equal("2024-02-29T00:00:00+00:00", (t >> 1.5).to_s)
  end

  # CRuby's DateTime has no + or >> of its own, so what redefines Date's
  # reaches it
  def test_date_arithmetic_redefined_reaches_a_date_time
    Date.class_eval do
      alias_method :__test_plus, :+
      alias_method :__test_shift, :>>
      define_method(:+) { |other| other == :week ? __test_plus(7) : __test_plus(other) }
      define_method(:>>) { |n| n == :year ? __test_shift(12) : __test_shift(n) }
    end
    t = DateTime.new(2024, 1, 31, 23, 30, 0, "-05:00")
    assert_equal("2024-02-07T23:30:00-05:00", (t + :week).to_s)
    assert_equal("2025-01-31T23:30:00-05:00", (t >> :year).to_s)
    assert_equal("2024-02-01T11:30:00-05:00", (t + Rational(1, 2)).to_s)
  ensure
    Date.class_eval do
      alias_method :+, :__test_plus
      alias_method :>>, :__test_shift
      remove_method :__test_plus
      remove_method :__test_shift
    end
  end

  def test_nanoseconds_to_and_from_a_time
    t = Time.at(1, 123_456_789, :nsec).utc
    assert_equal Rational(123_456_789, 1_000_000_000), t.to_datetime.sec_fraction
    assert_equal 123_456_789, t.to_datetime.to_time.nsec
    assert_equal 123_456_789, Time.parse("2000-01-01T00:00:00.123456789Z").nsec
  end

  def test_to_time_keeps_the_offset
    t = DateTime.new(2024, 1, 15, 23, 30, Rational(61, 2), "-05:00").to_time
    assert_equal("2024-01-15 23:30:30.500 -0500", t.strftime("%F %T.%L %z"))
  end

  def test_strptime_day_of_year
    assert_equal("2024-01-15T10:00:00+00:00", DateTime.strptime("2024 015 10", "%Y %j %H").to_s)
  end

  def test_frozen
    d = DateTime.new(2005, 2, 21, 23, 2, 3, "-05:00").freeze
    assert_equal([2005, 2, 21, 23, 2, 3], [d.year, d.mon, d.mday, d.hour, d.min, d.sec])
    assert_equal("2005-02-21T23:02:03-05:00", d.to_s)
  end
end
