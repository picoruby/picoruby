class TimeTest < Picotest::Test
  def test_new_with_string_fields
    assert_equal(Time.new(2000, 1, 1).to_i, Time.new("2000", "1", "1").to_i)
    assert_equal(Time.new(2000, 1, 2, 3).to_i, Time.new("2000", 1, "2", "3").to_i)
  end

  def test_env_without_tz
    saved = ENV["TZ"]
    ENV.delete("TZ")
    Time.local(2005, 1, 1) # mktime() reads TZ whatever ENV does
    offset = Time.at(0).utc_offset
    other = offset == 0 ? "EST5" : "UTC0"
    ENV["TZ"] = other
    ENV.delete("TZ")
    assert_equal offset, Time.at(0).utc_offset
    ENV["TZ"] = other
    ENV["TZ"] = nil
    assert_equal offset, Time.at(0).utc_offset
  ensure
    ENV["TZ"] = saved
  end

  def test_before_1970_with_a_fraction
    t = Time.at(-0.5)
    assert_equal(-1, t.to_i)
    assert_equal(500000, t.usec)
    t = Time.utc(1969, 12, 31, 23, 59, 59, 250000)
    assert_equal(-1, t.to_i)
    assert_equal(250000, t.usec)
    assert_equal(59, t.sec)
  end

  def test_round_floor_ceil_to_the_microsecond
    assert_equal(123000, Time.at(10, 123249).floor(3).usec)
    assert_equal(124000, Time.at(10, 123751).ceil(3).usec)
    assert_equal(123000, Time.at(10, 123249).round(3).usec)
    assert_equal(124000, Time.at(10, 123751).round(3).usec)
    assert_equal(999751, (Time.at(10) - 249 / 1000000.0).usec)
  end

  def test_usec_argument_range
    assert_raise(ArgumentError) { Time.utc(2000, 1, 1, 0, 0, 0, 1_000_000) }
    assert_raise(ArgumentError) { Time.utc(2000, 1, 1, 0, 0, 0, -1) }
    assert_raise(ArgumentError) { Time.local(2000, 1, 1, 0, 0, 0, 1_500_000) }
    assert_equal(999999, Time.utc(2000, 1, 1, 0, 0, 0, 999999).usec)
  end

  def test_seconds_fraction_stays_in_its_second
    t = Time.utc(2000, 1, 1, 0, 0, 0.9999997)
    assert_equal(946684800, t.to_i)
    assert_equal(0, t.sec)
    assert_equal(999999, t.usec)
  end

  # whatever zone the test runs in: the offset is the one in effect at
  # that time, daylight saving time included
  def test_utc_offset_is_that_of_the_time
    [1, 7].each do |mon|
      t = Time.local(2026, mon, 1, 12)
      fields_as_utc = Time.utc(t.year, t.mon, t.mday, t.hour, t.min, t.sec)
      assert_equal(fields_as_utc.to_i - t.to_i, t.utc_offset)
    end
  end

  def test_at_and_to_i
    assert_equal(0, Time.at(0).to_i)
    assert_equal(1234567890, Time.at(1234567890).to_i)
    assert_equal(-1, Time.at(-1).to_i)
  end

  def test_to_f
    assert_equal(Float, Time.at(0).to_f.class)
    assert_in_delta(1234567890.0, Time.at(1234567890).to_f)
  end

  def test_new_from_string
    t = Time.new("2026-11-05 12:00:00")
    assert_equal([2026, 11, 5, 12, 0, 0], [t.year, t.mon, t.mday, t.hour, t.min, t.sec])
    assert_false(t.utc?)
    t = Time.new("2026-11-05 12:00:00.5 +09:00")
    assert_equal(500000, t.usec)
    assert_equal(32400, t.utc_offset)
    assert_equal(1793847600, t.to_i)
    assert_true(Time.new("2026-11-05 12:00:00 UTC").utc?)
    # a signed year, as CRuby takes
    assert_equal(-1, Time.new("-0001-01-01 00:00:00 UTC").year)
    assert_equal(-62198755200, Time.new("-0001-01-01 00:00:00 UTC").to_i)
    assert_equal(2024, Time.new("+2024-01-01 00:00:00 UTC").year)
    assert_equal(1793880000, Time.new("2026-11-05 12:00:00 UTC").to_i)
    assert_true(Time.new("2026-11-05T12:00:00Z").utc?)
    assert_equal(1793880000, Time.new("2026-11-05T12:00:00+09:00").to_i + 9 * 3600)
    assert_equal(1793880000, Time.new("2026-11-05 12:00:00 +0900").to_i + 9 * 3600)
    assert_equal(2026, Time.new("2026").year)
    assert_equal([1, 1, 0], [Time.new("2026").mon, Time.new("2026").mday, Time.new("2026").hour])
    assert_equal(123456, Time.new("2026-11-05 12:00:00.123456789").usec)
    assert_raise(ArgumentError) { Time.new("2026-11-05") }
    assert_raise(ArgumentError) { Time.new("2026-11-05 12:00") }
    assert_raise(ArgumentError) { Time.new("2026-11-05 12:00:00 JST") }
    assert_raise(ArgumentError) { Time.new("2026-11-05 25:00:00") }
    assert_raise(ArgumentError) { Time.new(" 2026-11-05 12:00:00") }
    assert_raise(ArgumentError) { Time.new("2026-11-05 12:00:00 ") }
    assert_raise(ArgumentError) { Time.new("2026-1-5 1:2:3") }
    assert_raise(ArgumentError) { Time.new("2026-11-05 12:00:00", 1) }
  end

  # "-00:00" is UTC, "+00:00" an offset of 0
  def test_a_negative_offset_of_zero_is_utc
    ["-00:00", "-0000", "-00", "-00:00:00", "-000000"].each do |zone|
      assert_true Time.new(2000, 1, 1, 0, 0, 0, zone).utc?
      assert_equal "UTC", Time.new(2000, 1, 1, 0, 0, 0, zone).zone
    end
    assert_true Time.new("2000-01-01 00:00:00 -00:00").utc?
    assert_true Time.at(0, in: "-00:00").utc?
    assert_true Time.at(0).getlocal("-00:00").utc?
    assert_false Time.new(2000, 1, 1, 0, 0, 0, "+00:00").utc?
    assert_false Time.new(2000, 1, 1, 0, 0, 0, "-00:00:01").utc?
    assert_equal(-1, Time.new(2000, 1, 1, 0, 0, 0, "-00:00:01").utc_offset)
  end

  def test_military_zones
    { "A" => 1, "I" => 9, "K" => 10, "M" => 12, "N" => -1, "Y" => -12 }.each do |zone, hours|
      t = Time.new(2000, 1, 1, 0, 0, 0, zone)
      assert_equal hours * 3600, t.utc_offset
      assert_false t.utc?
    end
    assert_true Time.new(2000, 1, 1, 0, 0, 0, "Z").utc?
    assert_raise(ArgumentError) { Time.new(2000, 1, 1, 0, 0, 0, "J") }
    assert_raise(ArgumentError) { Time.new(2000, 1, 1, 0, 0, 0, "a") }
  end

  def test_a_malformed_offset
    ["+09:", "+0900:", "+09:00:", "+09:0030", "+0900:30", "+0/:00", "+//:00", "+09:/0", "+ 9:00", "+9:00", "+24:00", "+09:60"].each do |zone|
      assert_raise(ArgumentError) { Time.new(2000, 1, 1, 0, 0, 0, zone) }
    end
    assert_equal 32430, Time.new(2000, 1, 1, 0, 0, 0, "+09:00:30").utc_offset
    assert_equal 32430, Time.new(2000, 1, 1, 0, 0, 0, "+090030").utc_offset
  end

  def test_new_in_keyword
    assert_true(Time.new("2026-11-05 12:00:00", in: "UTC").utc?)
    assert_equal(1793880000, Time.new("2026-11-05 12:00:00", in: "UTC").to_i)
    assert_equal(32400, Time.new("2026-11-05 12:00:00", in: "+09:00").utc_offset)
    # the string's own zone wins
    assert_equal(3600, Time.new("2026-11-05 12:00:00 +01:00", in: "UTC").utc_offset)
    assert_true(Time.new(2026, 11, 5, 12, 0, 0, in: "UTC").utc?)
    assert_equal(1793880000, Time.new(2026, 11, 5, 12, 0, 0, in: "UTC").to_i)
    assert_equal(32400, Time.new(2026, 11, 5, 12, 0, 0, in: "+09:00").utc_offset)
    assert_equal(2026, Time.new(2026, in: "UTC").year)
    assert_raise(ArgumentError) { Time.new(2026, 11, 5, 12, 0, 0, "+09:00", in: "UTC") }
    assert_true(Time.new(in: "UTC").utc?)
    assert_equal(32400, Time.new(in: "+09:00").utc_offset)
  end

  def test_utc_and_local_take_usec
    assert_equal(123456, Time.utc(2026, 11, 5, 12, 0, 0, 123456).usec)
    assert_equal(1793880000, Time.utc(2026, 11, 5, 12, 0, 0, 123456).to_i)
    assert_equal(123456, Time.local(2026, 11, 5, 12, 0, 0, 123456).usec)
    assert_equal(500000, Time.utc(2026, 11, 5, 12, 0, 0, 500000.0).usec)
  end

  # mktime() of some C libraries refuses the years before 1900, or takes 0 to
  # 99 for 1900 to 1999
  def test_local_before_1900
    [0, 39, 1000, 1582, 1800, 1899].each do |year|
      t = Time.local(year, 3, 4, 5, 6, 7)
      assert_equal([year, 3, 4, 5, 6, 7], [t.year, t.mon, t.mday, t.hour, t.min, t.sec])
      assert(t < Time.local(1900, 1, 1))
    end
    t = Time.local(1899, 12, 31, 23, 59, 59)
    assert_equal(1, Time.local(1900, 1, 1).to_i - t.to_i)
  end

  # mktime() gives -1 for this one, and for a failure
  def test_local_second_before_the_epoch
    t = Time.at(-1)
    assert_equal(-1, Time.local(t.year, t.mon, t.mday, t.hour, t.min, t.sec).to_i)
  end

  def test_local_fields
    t = Time.local(2025, 3, 4, 5, 6, 7)
    assert_equal(2025, t.year)
    assert_equal(3, t.mon)
    assert_equal(4, t.mday)
    assert_equal(5, t.hour)
    assert_equal(6, t.min)
    assert_equal(7, t.sec)
    assert_equal(0, t.usec)
    # 2025-03-04 is a Tuesday
    assert_equal(2, t.wday)
  end

  def test_local_defaults
    t = Time.local(2025)
    assert_equal(2025, t.year)
    assert_equal(1, t.mon)
    assert_equal(1, t.mday)
    assert_equal(0, t.hour)
    assert_equal(0, t.min)
    assert_equal(0, t.sec)
    assert_equal(0, t.usec)
  end

  def test_new_with_args
    t = Time.new(2025, 3, 4, 5, 6, 7)
    assert_equal(2025, t.year)
    assert_equal(3, t.mon)
    assert_equal(4, t.mday)
    assert_equal(5, t.hour)
    assert_equal(6, t.min)
    assert_equal(7, t.sec)
  end

  def test_new_without_args_returns_current_time
    d = Time.new.to_i - Time.now.to_i
    assert(d.abs <= 1)
  end

  def test_now_is_reasonably_recent
    # 1700000000 is 2023-11-14; any correct clock is after this
    assert(1700000000 < Time.now.to_i)
  end

  def test_float_sec
    t = Time.local(2025, 1, 1, 0, 0, 1.5)
    assert_equal(1, t.sec)
    assert_equal(500000, t.usec)
  end

  def test_float_sec_rounds_usec
    # 0.1 is not exactly representable; usec must round to 100000,
    # not truncate to 99999
    t = Time.local(2025, 1, 1, 0, 0, 0.1)
    assert_equal(100000, t.usec)
  end

  def test_float_sec_to_f
    t0 = Time.local(2025, 1, 1, 0, 0, 0)
    t1 = Time.local(2025, 1, 1, 0, 0, 1.5)
    assert_in_delta(1.5, t1.to_f - t0.to_f)
  end

  def test_sec_out_of_range
    assert_raise(ArgumentError) { Time.local(2025, 1, 1, 0, 0, 61) }
    assert_raise(ArgumentError) { Time.local(2025, 1, 1, 0, 0, -1) }
    assert_raise(ArgumentError) { Time.local(2025, 1, 1, 0, 0, 60.5) }
    assert_raise(ArgumentError) { Time.local(2025, 1, 1, 0, 0, -0.5) }
  end

  def test_sec_infinity
    inf = 1.0 / 0.0
    assert_raise(ArgumentError) { Time.local(2025, 1, 1, 0, 0, inf) }
    assert_raise(ArgumentError) { Time.local(2025, 1, 1, 0, 0, -inf) }
  end

  def test_sec_nan
    nan = 0.0 / 0.0
    if femtoruby?
      assert_raise(RangeError) { Time.local(2025, 1, 1, 0, 0, nan) }
    else
      assert_raise(FloatDomainError) { Time.local(2025, 1, 1, 0, 0, nan) }
    end
  end

  def test_sec_60_is_allowed
    # Leap second notation is accepted
    t = Time.local(2025, 12, 31, 23, 59, 60)
    assert_equal(Time, t.class)
  end

  def test_field_out_of_range
    assert_raise(ArgumentError) { Time.local(2025, 0) }
    assert_raise(ArgumentError) { Time.local(2025, 13) }
    assert_raise(ArgumentError) { Time.local(2025, 1, 0) }
    assert_raise(ArgumentError) { Time.local(2025, 1, 32) }
    assert_raise(ArgumentError) { Time.local(2025, 1, 1, 24) }
    assert_raise(ArgumentError) { Time.local(2025, 1, 1, 0, 60) }
  end

  def test_at_in_keyword
    t = Time.at(0, in: "UTC")
    assert_true(t.utc?)
    assert_equal("1970-01-01 00:00:00 UTC", t.to_s)
    t = Time.at(0, in: "-03:00")
    assert_equal(0, t.to_i)
    assert_equal("1969-12-31 21:00:00 -0300", t.to_s)
    assert_equal(3600, Time.at(0, in: 3600).utc_offset)
    t = Time.at(1.5, in: "+09:00")
    assert_equal([1, 500000, 32400], [t.to_i, t.usec, t.utc_offset])
    t = Time.at(1, 500, in: "+09:00")
    assert_equal([1, 500, 32400], [t.to_i, t.usec, t.utc_offset])
    t = Time.at(1, 500, :millisecond, in: "+09:00")
    assert_equal([1, 500000, 32400], [t.to_i, t.usec, t.utc_offset])
    # another Time: the same moment in the zone, and its own without one
    utc = Time.utc(2024, 3, 1)
    assert_equal("2024-03-01 09:00:00 +0900", Time.at(utc, in: "+09:00").to_s)
    assert_true(utc.utc?)
    assert_true(Time.at(utc, in: nil).utc?)
    assert_equal(Time.at(0).utc_offset, Time.at(0, in: nil).utc_offset)
    assert_raise(ArgumentError) { Time.at(0, in: "bad") }
    assert_raise(ArgumentError) { Time.at(0, foo: 1) }
    assert_raise(ArgumentError) { Time.at(0, in: "UTC", foo: 1) }
    assert_raise(ArgumentError) { Time.at(0, in: nil, foo: 1) }
    assert_raise(ArgumentError) { Time.new(2024, in: "UTC", foo: 1) }
    assert_raise(ArgumentError) { Time.at(in: "UTC") }
  end

  def test_wrong_number_of_arguments
    assert_raise(ArgumentError) { Time.local }
    # the 7th argument of Time.local is the microseconds
    assert_equal(0, Time.local(2025, 1, 1, 0, 0, 0, 0).usec)
    assert_raise(ArgumentError) { Time.local(2025, 1, 1, 0, 0, 0, 0, 0) }
    assert_raise(ArgumentError) { Time.new(2025, 1, 1, 0, 0, 0, 0, 0) }
    # the 7th argument of Time.new is the UTC offset
    assert_equal(0, Time.new(2025, 1, 1, 0, 0, 0, 0).utc_offset)
    assert_raise(ArgumentError) { Time.at }
    assert_raise(ArgumentError) { Time.at(1, 2, :usec, 4) }
  end

  def test_comparison
    t1 = Time.at(100)
    t2 = Time.at(200)
    t3 = Time.at(100)
    assert(t1 < t2)
    assert(t1 <= t2)
    assert(t1 <= t3)
    assert(t2 > t1)
    assert(t2 >= t1)
    assert(t1 >= t3)
    assert(t1 == t3)
    assert_false(t1 == t2)
    assert_equal(-1, t1 <=> t2)
    assert_equal(0, t1 <=> t3)
    assert_equal(1, t2 <=> t1)
  end

  def test_comparison_with_other_type
    assert_raise(ArgumentError) { Time.at(0) < 1 }
    assert_raise(ArgumentError) { Time.at(0) > 1 }
  end

  def test_compare_with_other_type
    t = Time.at(0)
    assert_nil(t <=> 1)
    assert_nil(t <=> nil)
    assert_nil(t <=> "s")
    assert_false(t == 1)
    assert_false(t == nil)
    assert_raise(ArgumentError) { t <= nil }
    assert_raise(ArgumentError) { t >= "s" }
  end

  # Time asks an object that is no Time for its own <=>
  class Stamp
    attr_reader :time

    def initialize(time)
      @time = time
    end

    def <=>(other)
      @time <=> (other.is_a?(Stamp) ? other.time : other)
    end
  end

  class Answer
    def initialize(value)
      @value = value
    end

    def <=>(other)
      @value
    end
  end

  class Echo
    def <=>(other)
      other <=> self
    end
  end

  def test_compare_asks_the_other
    skip "mruby/c does not ask" if RUBY_ENGINE == "mruby/c"
    t = Time.at(100)
    before = Stamp.new(Time.at(50))
    same = Stamp.new(Time.at(100))
    after = Stamp.new(Time.at(200))
    assert_equal([1, 0, -1], [t <=> before, t <=> same, t <=> after])
    assert_true(t == same)
    assert_false(t == after)
    assert_true(t < after)
    assert_false(t < same)
    assert_true(t <= same)
    assert_true(t > before)
    assert_true(t >= same)
    assert_false(t >= after)
    assert_true(t.between?(before, after))
    assert_false(t.between?(after, after))
    assert_true(t.clamp(before, same) == t)
    assert_true(t.clamp(before, before).equal?(before))
    assert_false(t.eql?(same))
  end

  def test_compare_with_the_answers_of_the_other
    skip "mruby/c does not ask" if RUBY_ENGINE == "mruby/c"
    t = Time.at(100)
    assert_equal(-1, t <=> Answer.new(2.5))
    assert_equal(1, t <=> Answer.new(-3))
    assert_nil(t <=> Answer.new(nil))
    assert_raise(ArgumentError) { t < Answer.new(nil) }
    assert_false(t == Answer.new(nil))
    # each asks the other: no answer, and no endless recursion
    assert_nil(t <=> Echo.new)
  end

  def test_compare_with_a_subclass
    skip "mruby/c has no Class.new" if RUBY_ENGINE == "mruby/c"
    sub = Class.new(Time)
    assert_equal(0, Time.at(100) <=> sub.at(100))
    assert_equal(-1, sub.at(100) <=> Time.at(200))
    assert_true(Time.at(100) == sub.at(100))
    assert_true(sub.at(200) > Time.at(100))
  end

  def test_add
    t = Time.at(100) + 50
    assert_equal(Time, t.class)
    assert_equal(150, t.to_i)
    t = Time.at(100) + 1.5
    assert_in_delta(101.5, t.to_f)
    assert_raise(TypeError) { Time.at(0) + "1" }
  end

  def test_sub_scalar
    t = Time.at(100) - 30
    assert_equal(Time, t.class)
    assert_equal(70, t.to_i)
    t = Time.at(100) - 0.5
    assert_in_delta(99.5, t.to_f)
  end

  def test_sub_time
    d = Time.at(200) - Time.at(100)
    assert_equal(Float, d.class)
    assert_in_delta(100.0, d)
    d = Time.at(100) - Time.at(200)
    assert_in_delta(-100.0, d)
  end

  def test_add_and_subtract_a_rational
    skip "no Rational in this build" unless Object.const_defined?(:Rational) && respond_to?(:Rational, true)
    t = Time.at(100)
    assert_equal 100_500_000, (t + Rational(1, 2)).to_i * 1_000_000 + (t + Rational(1, 2)).usec
    assert_equal [99, 500_000], [(t - Rational(1, 2)).to_i, (t - Rational(1, 2)).usec]
    assert_equal [99, 500_000], [(t + Rational(-1, 2)).to_i, (t + Rational(-1, 2)).usec]
    # the time before it to the microsecond, on either side
    assert_equal [100, 333_333], [(t + Rational(1, 3)).to_i, (t + Rational(1, 3)).usec]
    assert_equal [99, 666_666], [(t - Rational(1, 3)).to_i, (t - Rational(1, 3)).usec]
  end

  class TimeTestInt
    def to_int = 5
  end

  class TimeTestNumericInt < Numeric
    def to_int = 5
  end if RUBY_ENGINE == "mruby"

  class TimeTestNumeric < Numeric
    def to_i = 5
    def to_f = 5.7
  end if RUBY_ENGINE == "mruby"

  class TimeTestToI
    def to_i = 5
  end

  class TimeTestExact
    def to_int = 2
    def to_r = Rational(5, 2)
  end

  class TimeTestNoInt
    def to_r = Rational(5, 2)
  end

  class TimeTestBadInt
    def to_int = 2.5
  end

  def test_rational_arithmetic_is_exact
    skip "no Rational in this build" unless Object.const_defined?(:Rational) && respond_to?(:Rational, true)
    # 0.3 less one part in 2**54, which a Float rounds up
    r = Rational(5404319552844595, 18014398509481984)
    assert_equal 299_999, (Time.at(0) + r).usec
    assert_equal 299_999, Time.at(r).usec
    assert_equal [-1, 700_000], [(Time.at(0) - r).to_i, (Time.at(0) - r).usec]
    # neither the numerator nor the denominator has to fit in 64 bits
    r = Rational(1, 2**70)
    assert_equal [100, 0], [(Time.at(100) + r).to_i, (Time.at(100) + r).usec]
    assert_equal [99, 999_999], [(Time.at(100) - r).to_i, (Time.at(100) - r).usec]
    r = Rational(2**70 + 1, 2**69)
    assert_equal [102, 0], [(Time.at(100) + r).to_i, (Time.at(100) + r).usec]
    assert_equal [97, 999_999], [(Time.at(100) - r).to_i, (Time.at(100) - r).usec]
    assert_raise(RangeError) { Time.at(0) + Rational(2**140, 3) }
    # -numerator does not fit in 64 bits
    t = Time.at(0) - Rational(-9223372036854775808, 10000001)
    assert_equal [922337111451, 766_435], [t.to_i, t.usec]
  end

  # A Time holds microseconds in 64 bits
  def test_out_of_range_is_a_range_error
    skip "the mruby/c Time does not check" if RUBY_ENGINE == "mruby/c"
    max = 9223372036854 # seconds
    assert_raise(RangeError) { Time.at(max + 1) }
    assert_raise(RangeError) { Time.at(max, 1_000_000) }
    assert_raise(RangeError) { Time.at(-max - 1, -1_000_000) }
    assert_raise(RangeError) { Time.at(0, 1.0e20) }
    assert_raise(RangeError) { Time.at(-max - 2) }
    assert_raise(RangeError) { Time.at(0) + (max + 1) }
    assert_raise(RangeError) { Time.at(0) - (max + 1) }
    assert_raise(RangeError) { Time.at(max / 2 + 1) + (max / 2 + 1) }
    assert_raise(RangeError) { Time.at(-max / 2 - 1) - (max / 2 + 2) }
    assert_raise(RangeError) { Time.at(0) + 1.0e20 }
    assert_raise(RangeError) { Time.at(-1.0e20) }
    assert_raise(RangeError) { Time.at(0.0 / 0.0) }
    # a difference is a Float, which has the range
    assert_equal 18_000_000_000_000.0, Time.at(9_000_000_000_000) - Time.at(-9_000_000_000_000)
    assert_equal(-18_000_000_000_000.0, Time.at(-9_000_000_000_000) - Time.at(9_000_000_000_000))
    return unless Object.const_defined?(:Rational) && respond_to?(:Rational, true)
    assert_raise(RangeError) { Time.at(0) + Rational(18446744073711, 2) }
    assert_raise(RangeError) { Time.at(0) - Rational(18446744073711, 2) }
    # these fit
    us = 9223372036854775807 - 86_400_000_000 * 2
    t = Time.at(0) - Rational(us, 1_000_000)
    assert_equal(-us, t.to_i * 1_000_000 + t.usec)
    t = Time.at(0) + Rational(-us, 1_000_000)
    assert_equal(-us, t.to_i * 1_000_000 + t.usec)
  end

  def test_numbers_are_converted
    return unless RUBY_ENGINE == "mruby"
    t = Time.at(100)
    assert_equal 105, (t + TimeTestInt.new).to_i
    assert_equal 95, (t - TimeTestInt.new).to_i
    assert_equal 5, Time.at(TimeTestInt.new).to_i
    # a Numeric of another class is converted too, by to_i without to_int
    assert_equal 105, (t + TimeTestNumericInt.new).to_i
    assert_equal [105, 0], [(t + TimeTestNumeric.new).to_i, (t + TimeTestNumeric.new).usec]
    assert_equal 95, (t - TimeTestNumeric.new).to_i
    assert_equal 5, Time.at(TimeTestNumeric.new).to_i
    # to_i is not enough for what is no Numeric
    assert_raise(TypeError) { t + TimeTestToI.new }
    # to_int gives an Integer
    assert_raise(TypeError) { t + TimeTestBadInt.new }
    # to_r alone is not enough, as in CRuby
    assert_raise(TypeError) { t + TimeTestNoInt.new }
    assert_raise(TypeError) { Time.at(TimeTestNoInt.new) }
    return unless Object.const_defined?(:Rational) && respond_to?(:Rational, true)
    assert_equal [102, 500_000], [(t + TimeTestExact.new).to_i, (t + TimeTestExact.new).usec]
    assert_equal [97, 500_000], [(t - TimeTestExact.new).to_i, (t - TimeTestExact.new).usec]
    assert_equal [2, 500_000], [Time.at(TimeTestExact.new).to_i, Time.at(TimeTestExact.new).usec]
  end

  # Forwards to a number and says so by respond_to_missing? alone
  class TimeTestProxy
    def initialize(number)
      @number = number
    end

    def respond_to_missing?(name, include_private = false) = @number.respond_to?(name)

    def method_missing(name, *args) = @number.__send__(name, *args)
  end if RUBY_ENGINE == "mruby"

  class TimeTestOwnRespondTo
    def respond_to?(name) = name == :to_int

    def to_int = 5
  end

  def test_a_number_with_a_respond_to_of_its_own
    return unless RUBY_ENGINE == "mruby"
    assert_equal 5, Time.at(TimeTestOwnRespondTo.new).to_i
  end

  def test_a_number_by_respond_to_missing
    return unless RUBY_ENGINE == "mruby"
    t = Time.at(100)
    n = TimeTestProxy.new(5)
    assert_equal 105, (t + n).to_i
    assert_equal 95, (t - n).to_i
    assert_equal 5, Time.at(n).to_i
    assert_equal 5, Time.at(0, n).usec
    assert_equal 5000, Time.at(0, n, :millisecond).usec
    assert_equal [5, 5, 5, 5, 5, 5], Time.utc(n, n, n, n, n, n).to_a[0, 6]
    assert_raise(TypeError) { t + TimeTestProxy.new("5") }
    assert_raise(TypeError) { Time.utc(TimeTestProxy.new("5")) }
    n = TimeTestProxy.new(1.5)
    assert_equal 1, Time.utc(2000, 1, n).day
    # with or without Rational in the build
    assert_equal [101, 500_000], [(t + n).to_i, (t + n).usec]
    assert_equal [98, 500_000], [(t - n).to_i, (t - n).usec]
  end

  class TimeTestIntegerP
    def integer? = true
  end

  # 2**32 + 1 does not become 1
  def test_a_field_past_32_bits
    return unless RUBY_ENGINE == "mruby"
    big = 4294967297.0
    error = begin
      Time.utc(2000, big)
      nil
    rescue ArgumentError, RangeError => e   # RangeError with Integers of 32 bits
      e
    end
    assert_true !error.nil?
    return if error.is_a?(RangeError)
    assert_raise(ArgumentError) { Time.utc(2000, 1, big) }
    assert_raise(ArgumentError) { Time.utc(2000, 1, 1, big) }
    assert_raise(ArgumentError) { Time.utc(2000, 1, 1, 0, big) }
    assert_raise(RangeError) { Time.utc(big + 1999) }
  end

  def test_string_fields_past_32_bits
    return unless RUBY_ENGINE == "mruby"
    ["4294967297", "18446744073709551617", "99999999999999999999999999"].each do |big|
      assert_raise(ArgumentError) { Time.utc(2000, big) }
      assert_raise(ArgumentError) { Time.utc(2000, 1, big) }
      assert_raise(ArgumentError) { Time.utc(2000, 1, 1, big) }
      assert_raise(ArgumentError) { Time.utc(2000, 1, 1, 0, big) }
      assert_raise(ArgumentError) { Time.utc(2000, "-" + big) }
    end
    ["", "-", "+", "_1", "1_", "1x"].each do |s|
      assert_raise(ArgumentError) { Time.utc(2000, s) }
    end
    assert_equal 12, Time.utc(2000, "+1_2").month
    assert_equal(-5, Time.utc("-5", 1).year)
    assert_equal 9, Time.utc(2000, "09").month
  end

  def test_an_offset_by_any_number
    return unless RUBY_ENGINE == "mruby"
    numbers = [3600, 3600.0, TimeTestProxy.new(3600)]
    numbers << Rational(3600) if Object.const_defined?(:Rational) && respond_to?(:Rational, true)
    numbers.each do |n|
      assert_equal 3600, Time.at(0, in: n).utc_offset
      assert_equal 3600, Time.now(in: n).utc_offset
      assert_equal 3600, Time.new(2000, 1, 1, 0, 0, 0, n).utc_offset
      assert_equal 3600, Time.new(2000, in: n).utc_offset
      assert_equal 3600, Time.new("2000-01-01 00:00:00", in: n).utc_offset
      assert_equal 3600, Time.at(0).getlocal(n).utc_offset
      assert_equal 3600, Time.at(0).localtime(n).utc_offset
    end
    assert_equal 5, Time.at(0, in: TimeTestInt.new).utc_offset
    assert_equal(-3600, Time.at(0, in: -3600.0).utc_offset)
    assert_raise(ArgumentError) { Time.at(0, in: 86400.0) }
    assert_raise(ArgumentError) { Time.at(0, in: 2_000_000_000.0) }
    # CRuby keeps the fraction of an offset; this Time has whole seconds
    assert_raise(ArgumentError) { Time.at(0, in: 3600.5) }
    assert_raise(ArgumentError) { Time.at(0, in: TimeTestProxy.new(3600.5)) }
    assert_equal 3600, Time.at(0, in: TimeTestProxy.new(3600.0)).utc_offset
    assert_raise(ArgumentError) { Time.at(0, in: 1e-30) }
    assert_raise(ArgumentError) { Time.at(0, in: 1e20) }
    assert_raise(TypeError) { Time.at(0, in: TimeTestToI.new) }
    assert_raise(TypeError) { Time.at(0, in: true) }
  end

  def test_fields_by_any_number
    return unless RUBY_ENGINE == "mruby"
    assert_equal [6, 5, 4, 3, 2, 2000], Time.utc(2000.75, 2.75, 3.75, 4.75, 5.75, 6).to_a[0, 6]
    n = TimeTestInt.new
    assert_equal [5, 5, 5, 5, 5, 5], Time.utc(n, n, n, n, n, n).to_a[0, 6]
    # the first month or day, and the hour or minute 0
    assert_equal [6, 0, 0, 1, 1, 2000], Time.utc(2000, nil, nil, nil, nil, 6).to_a[0, 6]
    assert_raise(TypeError) { Time.utc(nil) }
    assert_raise(TypeError) { Time.utc(2000, TimeTestToI.new) }
    assert_raise(TypeError) { Time.utc(2000, TimeTestBadInt.new) }
    assert_raise(RangeError) { Time.utc(2000, 0.0 / 0.0) }
    assert_raise(ArgumentError) { Time.utc(2000, 1, 32.5) }
    # integer? without to_i is no number
    assert_raise(TypeError) { Time.utc(TimeTestIntegerP.new) }
    assert_raise(TypeError) { Time.at(TimeTestIntegerP.new) }
    return unless Object.const_defined?(:Rational) && respond_to?(:Rational, true)
    assert_equal [0, 0, 0, 1, 2, 2000], Time.utc(2000, Rational(11, 4)).to_a[0, 6]
  end

  def test_what_is_no_number_is_a_type_error
    t = Time.at(100)
    assert_raise(TypeError) { t + nil }
    assert_raise(TypeError) { t - nil }
    assert_raise(TypeError) { t + "1" }
    assert_raise(TypeError) { t - "1" }
    assert_raise(TypeError) { t + t }
    return unless RUBY_ENGINE == "mruby"
    assert_raise(TypeError) { Time.at("1") }
    assert_raise(TypeError) { Time.at(nil) }
  end

  def test_subtract_a_time_of_a_subclass
    return unless RUBY_ENGINE == "mruby"
    assert_equal(-5.0, Time.at(100) - Class.new(Time).at(105))
  end

  def test_roundtrip_local_at
    t = Time.local(2025, 3, 4, 5, 6, 7)
    u = Time.at(t.to_i)
    assert(t == u)
    assert_equal(t.to_s, u.to_s)
  end

  def test_to_s
    t = Time.local(2025, 3, 4, 5, 6, 7)
    assert(t.to_s.include?("2025-03-04 05:06:07"))
  end

  def test_inspect
    t = Time.local(2025, 3, 4, 5, 6, 7.5)
    # CRuby prints the fraction without trailing zeros
    assert(t.inspect.include?("2025-03-04 05:06:07.5 "))
  end

  def test_wday_predicates
    # 2025-03-04 is a Tuesday, 2025-03-09 is a Sunday
    t = Time.local(2025, 3, 4)
    assert(t.tuesday?)
    assert_false(t.monday?)
    assert_false(t.sunday?)
    assert(Time.local(2025, 3, 9).sunday?)
  end

  def test_unixtime_offset
    assert_equal(Integer, Time.unixtime_offset.class)
  end

  def test_time_methods
    # sig/time.rbs declares self.time_methods, but the mruby VM impl
    # registers it as an instance method only, so call it on an instance
    assert_equal(Time::TimeMethods, Time.time_methods.class)
  end

  # An internal table of C functions (issue #614)
  def test_time_methods_cannot_be_copied
    methods = Time.time_methods
    assert_raise(TypeError) { methods.dup }
    assert_raise(TypeError) { methods.clone } if methods.respond_to?(:clone)
  end

  # ---- UTC, offsets and zones ----

  def test_utc_constructor
    t = Time.utc(2025, 3, 4, 5, 6, 7)
    assert_true(t.utc?)
    assert_equal(0, t.utc_offset)
    assert_equal("UTC", t.zone)
    assert_equal(1741064767, t.to_i)
    assert_equal(5, t.hour)
    assert_equal(2, t.wday)
    assert_equal(63, t.yday)
    assert_equal("2025-03-04 05:06:07 UTC", t.to_s)
    assert_equal(Time.utc(2025, 3, 4, 5, 6, 7).to_i, Time.gm(2025, 3, 4, 5, 6, 7).to_i)
  end

  def test_utc_and_getutc
    local = Time.at(1741064767)
    assert_false(local.utc?)
    copy = local.getutc
    assert_true(copy.utc?)
    assert_false(local.utc?)
    assert_equal(5, copy.hour)
    assert_equal(local.to_i, copy.to_i)
    assert_equal(local, copy)
    local.utc
    assert_true(local.utc?)
    assert_equal(5, local.hour)
  end

  # A zone object gives the offset it has at the time, whichever way its
  # utc_to_local hands the local time back
  class WallClockZone
    def utc_to_local(t) = Time.utc(t.year, t.month, t.day, t.hour + 9, t.min, t.sec)
  end

  class OffsetZone
    def utc_to_local(t) = t.getlocal("-05:00")
  end

  def test_getlocal_and_localtime_with_a_zone_object
    t = Time.utc(2025, 3, 4, 5, 6, 7)
    l = t.getlocal(WallClockZone.new)
    assert_equal(9 * 3600, l.utc_offset)
    assert_equal(14, l.hour)
    assert_equal(t.to_i, l.to_i)
    assert_equal(-5 * 3600, t.getlocal(OffsetZone.new).utc_offset)
    t.localtime(WallClockZone.new)
    assert_equal(9 * 3600, t.utc_offset)
    # mruby/c has no TypeError of its own for it
    assert_raise(RUBY_ENGINE == "mruby" ? TypeError : ArgumentError) { t.getlocal(Object.new) }
  end

  # 5 hours west of UTC, and 4 in the summer of 2005
  class SummerZone
    SUMMER = 1112511600 # 2005-04-03 07:00:00 UTC
    WINTER = 1130652000 # 2005-10-30 06:00:00 UTC

    def offset(i) = SUMMER <= i && i < WINTER ? -14400 : -18000
    def utc_to_local(t) = t + offset(t.to_i)
    def dst?(t) = offset(t.to_i) == -14400
    def abbr(t) = dst?(t) ? "EDT" : "EST"

    def local_to_utc(t)
      as_summer = t.to_i + 14400
      t + (SUMMER <= as_summer && as_summer < WINTER ? 14400 : 18000)
    end
  end

  # one whose methods return seconds, and which has no name and no dst?
  class SecondsZone
    def utc_to_local(t) = t.to_i + 1800
    def local_to_utc(t) = t.to_i - 1800
  end

  class OneWayZone
    def local_to_utc(t) = t - 60
  end

  # records what it is asked with
  class AskedZone
    attr_reader :asked
    def utc_to_local(t)
      @asked = [t.hour, t.utc_offset, t.to_i, t.nsec]
      t
    end

    def local_to_utc(t)
      @asked = [t.hour, t.utc_offset, t.to_i, t.nsec]
      t
    end
  end

  def test_new_with_a_zone_object
    return unless RUBY_ENGINE == "mruby"
    z = SummerZone.new
    t = Time.new(2005, 10, 30, 0, 59, 59, z)
    assert_equal ["2005-10-30 00:59:59 -0400", 1130648399], [t.to_s, t.to_i]
    assert_true t.zone.equal?(z)
    assert_equal ["2005-01-01 00:00:00 -0500", 1104555600], [Time.new(2005, in: z).to_s, Time.new(2005, in: z).to_i]
    t = Time.new("2005-07-02 03:04:05.5", in: z)
    assert_equal ["2005-07-02 03:04:05 -0400", 500_000_000], [t.to_s, t.nsec]
    assert_true t.zone.equal?(z)
    # the String's own zone wins
    t = Time.new("2005-01-02 03:04:05 +09:00", in: z)
    assert_equal [32400, nil], [t.utc_offset, t.zone]
    # an hour that the zone skips, and one that it has twice
    t = Time.new(2005, 4, 3, 2, 30, 0, z)
    assert_equal ["2005-04-03 02:30:00 -0500", 1112513400], [t.to_s, t.to_i]
    assert_equal 1130650200, Time.new(2005, 10, 30, 1, 30, 0, z).to_i
    t = Time.new(2000, 1, 1, 0, 0, 0, SecondsZone.new)
    assert_equal ["2000-01-01 00:00:00 +0030", 946683000], [t.to_s, t.to_i]
  end

  def test_at_and_now_with_a_zone_object
    return unless RUBY_ENGINE == "mruby"
    z = SummerZone.new
    t = Time.at(1, 250, :millisecond, in: z)
    assert_equal ["1969-12-31 19:00:01 -0500", 250_000_000], [t.to_s, t.nsec]
    assert_true t.zone.equal?(z)
    assert_true Time.at(t).zone.equal?(z)
    assert_equal [-18000, true], [Time.at(t).utc_offset, Time.at(Time.at(0), in: z).zone.equal?(z)]
    assert_equal 1800, Time.at(0, in: SecondsZone.new).utc_offset
    assert_true Time.now(in: z).zone.equal?(z)
    assert_equal(-18000, Time.now(in: z).utc_offset)
    assert_true Time.new(in: z).zone.equal?(z)
    assert_equal 32400, Time.now(in: "+09:00").utc_offset
    assert_true Time.now(in: "UTC").utc?
    assert_raise(ArgumentError) { Time.now(foo: 1) }
    assert_raise(ArgumentError) { Time.now(1) }
  end

  def test_arithmetic_asks_the_zone_object
    return unless RUBY_ENGINE == "mruby"
    z = SummerZone.new
    t = Time.new(2005, 10, 30, 0, 59, 59, z)
    assert_equal "2005-10-30 01:00:00 -0400", (t + 1).to_s
    later = t + 3601
    assert_equal ["2005-10-30 01:00:00 -0500", 3601.0], [later.to_s, later - t]
    assert_equal "2005-10-30 00:59:59 -0400", (later - 3601).to_s
    assert_true (later - 3601).zone.equal?(z)
    r = Time.new(2005, 10, 30, 1, 59, 59.75, z).round
    assert_equal ["2005-10-30 01:00:00 -0500", true], [r.to_s, r.zone.equal?(z)]
    # without utc_to_local the sum is a local time
    t = Time.new(2000, 1, 1, 5, 0, 0, OneWayZone.new)
    assert_equal 60, t.utc_offset
    assert_equal [t.to_i + 1, Time.at(t.to_i).utc_offset], [(t + 1).to_i, (t + 1).utc_offset]
  end

  def test_dst_and_abbreviation_of_a_zone_object
    return unless RUBY_ENGINE == "mruby"
    z = SummerZone.new
    summer = Time.new(2005, 7, 1, 0, 0, 0, z)
    winter = Time.new(2005, 1, 1, 0, 0, 0, z)
    assert_equal [true, true, "EDT -0400"], [summer.dst?, summer.isdst, summer.strftime("%Z %z")]
    assert_equal [false, false, "EST -0500"], [winter.dst?, winter.isdst, winter.strftime("%Z %z")]
    assert_true summer.to_a.last.equal?(z)
    t = Time.at(0, in: SecondsZone.new)
    assert_equal [false, "|"], [t.dst?, t.strftime("%Z|")]
  end

  def test_the_zone_object_goes_with_the_zone
    return unless RUBY_ENGINE == "mruby"
    z = SummerZone.new
    t = Time.new(2005, 10, 30, 0, 59, 59, z)
    assert_true t.dup.zone.equal?(z)
    assert_true t.clone.zone.equal?(z)
    assert_equal ["UTC", nil], [t.getutc.zone, t.getlocal("+09:00").zone]
    assert_equal ["UTC", "UTC"], [t.dup.utc.zone, (t.dup.utc + 1).zone]
    u = t.dup.localtime("+09:00")
    assert_equal ["2005-10-30 13:59:59 +0900", nil, 32400], [u.to_s, u.zone, (u + 1).utc_offset]
    assert_true t.zone.equal?(z)
    assert_true Time.at(0).localtime(z).zone.equal?(z)
    assert_true Time.at(0).getlocal(z).zone.equal?(z)
    assert_true t.eql?(t.getutc)
    assert_equal t.getutc.hash, t.hash
    assert_equal [], t.instance_variables
  end

  def test_what_a_zone_object_is_asked_with
    return unless RUBY_ENGINE == "mruby"
    z = AskedZone.new
    Time.at(3600, 5, :nsec, in: z)
    assert_equal [1, 0, 3600, 0], z.asked
    Time.new(2000, 1, 1, 5, 0, 0.5, z)
    assert_equal [5, 0, 946702800, 0], z.asked
  end

  # as a delegator has the methods of its zone
  class ForwardedZone
    def respond_to_missing?(name, include_private = false)
      name == :utc_to_local || name == :local_to_utc || name == :dst? || name == :abbr
    end

    def method_missing(name, time)
      case name
      when :utc_to_local then time + 3600
      when :local_to_utc then time - 3600
      when :dst? then true
      else "FWD"
      end
    end
  end if RUBY_ENGINE == "mruby"

  def test_a_zone_object_by_respond_to_missing
    return unless RUBY_ENGINE == "mruby"
    zone = ForwardedZone.new
    assert_equal 3600, Time.at(0, in: zone).utc_offset
    t = Time.new(2000, 1, 1, 0, 0, 0, zone)
    assert_equal [3600, 0], [t.utc_offset, t.hour]
    assert_equal zone, t.zone
    assert_true t.dst?
    assert_true t.isdst
    assert_equal "FWD", t.strftime("%Z")
  end

  def test_not_a_zone_object
    return unless RUBY_ENGINE == "mruby"
    assert_raise(TypeError) { Time.at(0, in: Object.new) }
    assert_raise(TypeError) { Time.at(0, in: true) }
    assert_raise(TypeError) { Time.at(0, in: OneWayZone.new) }
    assert_raise(TypeError) { Time.at(0).localtime([]) }
    assert_raise(TypeError) { Time.new(2000, 1, 1, 0, 0, 0, OffsetZone.new) }
    assert_raise(TypeError) { Time.new("2000-01-01 00:00:00", in: Object.new) }
  end

  def test_getlocal_and_localtime
    t = Time.utc(2025, 3, 4, 5, 6, 7)
    l = t.getlocal
    assert_false(l.utc?)
    assert_equal(t.to_i, l.to_i)
    assert_equal(t.hour, (l.hour - l.utc_offset / 3600) % 24)
    t.localtime
    assert_false(t.utc?)
  end

  def test_fixed_offset
    t = Time.new(2025, 3, 4, 5, 6, 7, "+09:00")
    assert_equal(32400, t.utc_offset)
    assert_equal(5, t.hour)
    assert_equal(1741032367, t.to_i)
    assert_nil(t.zone)
    assert_equal("2025-03-04 05:06:07 +0900", t.to_s)
    assert_equal(1741032367, Time.new(2025, 3, 4, 5, 6, 7, "+0900").to_i)
    assert_equal(1741032367 + 9 * 3600, Time.new(2025, 3, 4, 5, 6, 7, "UTC").to_i)
    assert_true(Time.new(2025, 3, 4, 5, 6, 7, "Z").utc?)
    assert_equal(1741032367, Time.new(2025, 3, 4, 5, 6, 7, 32400).to_i)
    assert_raise(ArgumentError) { Time.new(2025, 3, 4, 5, 6, 7, "nowhere") }
    assert_equal(15, t.getlocal("-05:00").hour)
  end

  def test_ten_argument_form
    # Time.local(sec, min, hour, mday, mon, year, wday, yday, isdst, zone), the order of to_a
    t = Time.local(7, 6, 5, 4, 3, 2025, nil, nil, false, nil)
    assert_equal([2025, 3, 4, 5, 6, 7], [t.year, t.mon, t.mday, t.hour, t.min, t.sec])
    u = Time.utc(7, 6, 5, 4, 3, 2025, nil, nil, false, nil)
    assert_true(u.utc?)
    assert_equal(1741064767, u.to_i)
    assert_raise(ArgumentError) { Time.local(1, 2, 3, 4, 5, 6, 7, 8, 9) }
  end

  def test_rational_seconds
    skip "no Rational in this build" unless Object.const_defined?(:Rational) && respond_to?(:Rational, true)
    t = Time.utc(2025, 3, 4, 5, 6, Rational(15, 2))
    assert_equal(7, t.sec)
    assert_equal(500000, t.usec)
  end

  def test_tv_sec_tv_usec_tv_nsec
    t = Time.at(1, 234567)
    assert_equal(1, t.tv_sec)
    assert_equal(234567, t.tv_usec)
    assert_equal(234567000, t.tv_nsec)
    # floored, as to_i and usec are
    t = Time.at(-1, 250000)
    assert_equal(-1, t.tv_sec)
    assert_equal(250000, t.tv_usec)
  end

  def test_to_r
    skip "no Rational in this build" unless Object.const_defined?(:Rational) && respond_to?(:Rational, true)
    assert_equal(Rational(5, 4), Time.at(1, 250000).to_r)
    assert_equal(Rational(-3, 4), Time.at(-1, 250000).to_r)
    assert_equal(Rational(3, 1), Time.at(3).to_r)
    assert_equal(Rational, Time.at(3).to_r.class)
    # exact, where to_f is not
    assert_equal(Rational(1741064767123457, 1000000), Time.at(1741064767, 123457).to_r)
  end

  def test_ctime
    t = Time.utc(2025, 3, 4, 5, 6, 7)
    assert_equal("Tue Mar  4 05:06:07 2025", t.ctime)
    assert_equal("Tue Mar  4 05:06:07 2025", t.asctime)
  end

  # with a TZ, where the platform knows its two offsets, in January and July
  def with_tz(tz, january, july)
    saved = ENV["TZ"]
    ENV["TZ"] = tz
    unless Time.local(2005, 1, 1).utc_offset == january && Time.local(2005, 7, 1).utc_offset == july
      skip "the platform does not read this TZ"
    end
    yield
  ensure
    if saved
      ENV["TZ"] = saved
    else
      ENV.delete("TZ")
    end
    # mktime() has the C library read TZ again
    Time.local(2005, 7, 1)
  end

  def test_an_hour_that_comes_twice
    with_tz("EST5EDT,M4.1.0,M10.5.0", -18000, -14400) do
      # standard time, as in CRuby
      assert_equal 1130652000, Time.local(2005, 10, 30, 1, 0, 0).to_i
      assert_equal 1130655599, Time.new(2005, 10, 30, 1, 59, 59).to_i
      assert_equal(-18000, Time.new(2005, 10, 30, 1, 0, 0).utc_offset)
      assert_equal 1130655600, Time.local(2005, 10, 30, 2, 0, 0).to_i
      assert_equal 1130648399, Time.local(2005, 10, 30, 0, 59, 59).to_i
      # unless the 9th of ten arguments says it is daylight saving time
      assert_equal 1130648400, Time.local(0, 0, 1, 30, 10, 2005, nil, nil, true, nil).to_i
      assert_equal 1130652000, Time.local(0, 0, 1, 30, 10, 2005, nil, nil, false, nil).to_i
      assert_equal 1130652000, Time.local(0, 0, 1, 30, 10, 2005, nil, nil, nil, nil).to_i
      # which changes no other time
      assert_equal 1120194000, Time.local(0, 0, 1, 1, 7, 2005, nil, nil, false, nil).to_i
      assert_equal 1104559200, Time.local(0, 0, 1, 1, 1, 2005, nil, nil, true, nil).to_i
      # an hour that is skipped
      assert_equal 1112513400, Time.local(2005, 4, 3, 2, 30, 0).to_i
      assert_equal 1112513400, Time.local(0, 30, 2, 3, 4, 2005, nil, nil, false, nil).to_i
      # there and back
      t = Time.at(1130648400)
      assert_equal t.to_i, Time.local(t.sec, t.min, t.hour, t.day, t.mon, t.year, nil, nil, t.isdst, nil).to_i
    end
  end

  def test_half_an_hour_that_comes_twice
    # Lord Howe Island: 10:30 east of UTC, 11:00 in the summer
    with_tz("<+1030>-10:30<+11>-11,M10.5.0,M3.5.0", 39600, 37800) do
      assert_equal 1111850100, Time.local(2005, 3, 27, 1, 45, 0).to_i
      assert_equal 1111848300, Time.local(0, 45, 1, 27, 3, 2005, nil, nil, true, nil).to_i
    end
  end

  def test_arithmetic_keeps_the_zone
    t = Time.utc(2025, 3, 4, 5, 6, 7)
    assert_true((t + 60).utc?)
    assert_true((t - 60).utc?)
    assert_equal(7, (t + 60).min)
    f = Time.new(2025, 3, 4, 5, 6, 7, "+09:00")
    assert_equal(32400, (f + 1).utc_offset)
  end

  def test_at_with_fraction
    assert_equal(500000, Time.at(1, 500000).usec)
    assert_equal(500000, Time.at(1, 500, :millisecond).usec)
    assert_equal(1, Time.at(1, 1500, :nsec).usec)
    assert_equal(250000, Time.at(1.25).usec)
    assert_equal(1, Time.at(1.25).to_i)
  end

  def test_at_with_a_time
    utc = Time.at(1741064767, 123456).utc
    t = Time.at(utc)
    assert_equal(utc, t)
    assert_equal(123456, t.usec)
    assert_true(t.utc?)

    fixed = Time.new(2025, 3, 4, 5, 6, 7, "+09:00")
    t = Time.at(fixed)
    assert_equal(fixed, t)
    assert_equal(5, t.hour)
    assert_equal(32400, t.utc_offset)

    # before 1970, with a fraction
    assert_equal(Time.at(-0.5), Time.at(Time.at(-0.5)))

    # a Time of its own
    local = Time.at(0)
    t = Time.at(local)
    t.utc
    assert_true(t.utc?)
    assert_false(local.utc?)
  end

  def test_at_with_a_time_and_a_fraction
    t = Time.at(0)
    assert_raise(TypeError) { Time.at(t, 1) }
    assert_raise(TypeError) { Time.at(t, 1, :usec) }
  end

  def test_eql_and_hash
    a = Time.at(1741064767)
    b = Time.at(1741064767)
    assert_true(a.eql?(b))
    assert_equal(a.hash, b.hash)
    assert_false(a.eql?(Time.at(1741064768)))
    assert_true(a.eql?(b.getutc))
  end

  def test_inspect_fraction
    assert_equal("2025-03-04 05:06:07 UTC", Time.utc(2025, 3, 4, 5, 6, 7).inspect)
    assert_equal("2025-03-04 05:06:07.5 UTC", Time.at(1741064767, 500000).utc.inspect)
  end

  def test_to_a
    a = Time.utc(2025, 3, 4, 5, 6, 7).to_a
    assert_equal([7, 6, 5, 4, 3, 2025, 2, 63, false, "UTC"], a)
  end

  def test_day_and_month_aliases
    t = Time.utc(2025, 3, 4)
    assert_equal(4, t.day)
    assert_equal(3, t.month)
  end

  # ---- strftime ----

  # the sign of a negative number counts in the width
  def test_strftime_of_a_negative_year
    t = Time.utc(-5, 1, 2)
    assert_equal("-0005|-00005|-5|   -5|    -5|-05", t.strftime("%Y|%6Y|%-Y|%_Y|%_6Y|%03Y"))
    assert_equal("-12345", Time.utc(-12345, 1, 2).strftime("%Y"))
  end

  def test_strftime_basic
    t = Time.utc(2025, 3, 4, 5, 6, 7)
    assert_equal("2025-03-04 05:06:07", t.strftime("%Y-%m-%d %H:%M:%S"))
    assert_equal("2025-03-04T05:06:07", t.strftime("%FT%T"))
    assert_equal("Tue Mar  4 05:06:07 2025", t.strftime("%c"))
    assert_equal("Tuesday March 063", t.strftime("%A %B %j"))
    assert_equal("Tue Mar", t.strftime("%a %b"))
    assert_equal("05 AM  5 am", t.strftime("%I %p %l %P"))
    assert_equal("4 04  4", t.strftime("%-d %d %e"))
    assert_equal("%", t.strftime("%%"))
    assert_equal("1741064767", t.strftime("%s"))
    assert_equal("TUE TUE am", t.strftime("%^a %#a %#p"))
    assert_equal("0000002025", t.strftime("%10Y"))
    assert_equal("25 20", t.strftime("%y %C"))
    assert_equal("2 2 09 09 10", t.strftime("%u %w %U %W %V"))
  end

  def test_strftime_zone
    assert_equal("+0000 +00:00 +00:00:00 UTC", Time.utc(2025).strftime("%z %:z %::z %Z"))
    assert_equal("+0900 +09:00", Time.new(2025, 1, 1, 0, 0, 0, "+09:00").strftime("%z %:z"))
    assert_equal("-0500", Time.new(2025, 1, 1, 0, 0, 0, "-05:00").strftime("%z"))
  end

  def test_strftime_fraction
    t = Time.at(1741064767, 123456).utc
    assert_equal("123 123456 123456000 12", t.strftime("%L %6N %N %2N"))
  end

  def test_strftime_week_based_year
    assert_equal("2020-53", Time.utc(2021, 1, 3).strftime("%G-%V"))
    assert_equal("2021-01", Time.utc(2021, 1, 4).strftime("%G-%V"))
  end

  # a Date-like receiver: the fields Strftime reads, nothing else. The
  # include happens in the test: the runner loads this file on CRuby too,
  # where Time::Strftime does not exist.
  class StrftimeDay
    def year = 2025
    def mon = 3
    def mday = 4
    def hour = 0
    def min = 0
    def sec = 0
    def wday = 2
    def yday = 63
    def nsec = 0
    def utc_offset = 0
    def zone = "+00:00"
    def to_i = 1741046400
  end

  def test_strftime_is_a_mixin
    assert_true(Time.ancestors.include?(Time::Strftime))
    StrftimeDay.include(Time::Strftime)
    day = StrftimeDay.new
    assert_equal("2025-03-04 Tue 00:00:00 +00:00", day.strftime("%F %a %T %:z"))
    assert_equal("March 4 1741046400 2025-10", day.strftime("%B %-d %s %G-%V"))
  end

  def test_iso8601
    assert_equal("2025-03-04T05:06:07Z", Time.utc(2025, 3, 4, 5, 6, 7).iso8601)
    assert_equal("2025-03-04T05:06:07.500Z", Time.at(1741064767, 500000).utc.iso8601(3))
    assert_equal("2025-03-04T05:06:07+09:00", Time.new(2025, 3, 4, 5, 6, 7, "+09:00").xmlschema)
  end

  # The expected values are CRuby's (time gem 0.5.0)
  def test_httpdate
    assert_equal("Mon, 15 Jan 2024 10:20:30 GMT", Time.utc(2024, 1, 15, 10, 20, 30).httpdate)
    assert_equal("Mon, 15 Jan 2024 10:20:30 GMT", Time.new(2024, 1, 15, 19, 20, 30, "+09:00").httpdate)
  end

  def test_rfc2822
    assert_equal("Mon, 15 Jan 2024 10:20:30 -0000", Time.utc(2024, 1, 15, 10, 20, 30).rfc2822)
    assert_equal("Mon, 15 Jan 2024 19:20:30 +0900", Time.new(2024, 1, 15, 19, 20, 30, "+09:00").rfc2822)
    assert_equal(Time.utc(2024, 1, 15, 10, 20, 30).rfc2822, Time.utc(2024, 1, 15, 10, 20, 30).rfc822)
  end

  def test_rfc2822_offset_zero_not_utc
    assert_equal("Mon, 15 Jan 2024 10:20:30 +0000", Time.new(2024, 1, 15, 10, 20, 30, "+00:00").rfc2822)
  end

  def test_rfc3339
    assert_equal("2024-01-15T10:20:30Z", Time.utc(2024, 1, 15, 10, 20, 30).rfc3339)
    assert_equal("2024-01-15T19:20:30+09:00", Time.new(2024, 1, 15, 19, 20, 30, "+09:00").rfc3339)
  end

  # The parsers are picoruby-date's; without it, Time.parse says so
  def test_parse_without_picoruby_date
    skip "no parser stubs on mruby/c" if femtoruby?
    skip "picoruby-date is built" if Object.const_defined?(:Date) || Time.singleton_class.const_defined?(:ZoneOffset, false)
    assert_false(Time.singleton_class.const_defined?(:ZoneOffset, false))
    assert_raise(NotImplementedError, "Time.parse needs picoruby-date") { Time.parse("2024-01-15 10:20:30 UTC") }
    assert_raise(NotImplementedError, "Time.httpdate needs picoruby-date") { Time.httpdate("Mon, 15 Jan 2024 10:20:30 GMT") }
    # a second call raises again instead of looping
    assert_raise(NotImplementedError) { Time.parse("2024-01-15") }
  end

  # A month may be its name, as CRuby's Time.utc("Nov") and Time.local take
  def test_month_name_argument
    assert_equal(784080000, Time.utc(1994, "Nov", 6).to_i)
    assert_equal(11, Time.utc(1994, "nov", 6).mon)
    assert_equal(11, Time.utc(1994, "NOV", 6).mon)
    assert_equal(12, Time.local(2001, "Dec", 1).mon)
    assert_equal(12, Time.new(2001, "Dec", 1).mon)
    assert_equal(11, Time.utc(1994, "11", 6).mon)
    assert_raise(ArgumentError) { Time.utc(1994, "Foo", 6) }
    assert_raise(ArgumentError) { Time.utc(1994, "November", 6) }
  end

  def test_round_floor_ceil
    t = Time.at(10, 500000)
    assert_equal(11, t.round.to_i)
    assert_equal(10, t.floor.to_i)
    assert_equal(11, t.ceil.to_i)
    assert_equal(0, t.round.usec)
    assert_equal(123000, Time.at(10, 123456).round(3).usec)
    assert_equal(123400, Time.at(10, 123456).floor(4).usec)
    assert_equal(123460, Time.at(10, 123456).ceil(5).usec)
  end

  def test_comparable
    t = Time.at(100)
    assert_true(t.between?(Time.at(99), Time.at(101)))
    assert_equal(Time.at(101), t.clamp(Time.at(101), Time.at(102)))
  end

  # Time has no succ, so a range of times holds times but gives none out
  def test_a_range_of_times
    assert_false(Time.at(100).respond_to?(:succ))
    # a Range there compares numbers and Strings only
    return if RUBY_ENGINE == "mruby/c"
    r = Time.at(100)..Time.at(102)
    assert_true(r === Time.at(101))
    assert_raise(TypeError) { r.each { |t| t } }
  end

  def test_subsec
    assert_equal(0, Time.at(1).subsec)
    assert_equal(250000000, Time.at(1, 250000).nsec)
  end

  def test_dup_and_clone
    t = Time.utc(2000, 1, 2, 3, 4, 5, 6)
    copies = [t.dup]
    copies << t.clone if t.respond_to?(:clone)   # mruby/c has no clone
    copies.each do |c|
      assert_equal(t, c)
      assert_equal(2000, c.year)
      assert_equal(6, c.usec)
      assert_true(c.utc?)
    end
    # the copy has a state of its own
    local = Time.at(0)
    copy = local.dup
    copy.utc
    assert_true(copy.utc?)
    assert_false(local.utc?)
  end

  # Time.allocate gives a Time with no state: its methods raise, as in CRuby
  def test_uninitialized
    skip "mruby/c has no Time.allocate" if RUBY_ENGINE == "mruby/c"
    t = Time.allocate
    assert_raise(TypeError) { t.to_i }
    assert_raise(TypeError) { t.to_f }
    assert_raise(TypeError) { t.to_s }
    assert_raise(TypeError) { t.inspect }
    assert_raise(TypeError) { t.year }
    assert_raise(TypeError) { t.utc }
    assert_raise(TypeError) { t.hash }
    assert_raise(TypeError) { t + 1 }
    assert_raise(TypeError) { t - 1 }
    assert_raise(TypeError) { Time.at(0) - t }
    assert_raise(TypeError) { Time.at(0) == t }
    assert_raise(TypeError) { t == Time.at(0) }
    assert_raise(TypeError) { t <=> Time.at(0) }
    assert_raise(TypeError) { t < Time.at(0) }
  end

  def test_new_with_precision
    s = "2000-01-02 03:04:05.123456"
    assert_equal [100_000, 123_000, 123_456], [1, 3, 6].map { |n| Time.new(s, precision: n).usec }
    assert_equal 120_000, Time.new(s, precision: 2.9).usec
    # all the digits
    assert_equal [123_456, 123_456, 123_456], [20, -1, nil].map { |n| Time.new(s, precision: n).usec }
    t = Time.new("2000-01-02 03:04:05.129", in: "+09:00", precision: 2)
    assert_equal [120_000, 32400], [t.usec, t.utc_offset]
    # no digit is left after the point
    assert_raise(ArgumentError) { Time.new(s, precision: 0) }
    assert_equal 5, Time.new("2000-01-02 03:04:05", precision: 0).sec
    assert_raise(TypeError) { Time.new(s, precision: "3") }
    zero = 0.0
    [1.0e100, -1.0e100, 1 / zero, zero / zero].each do |n|
      assert_raise(RangeError) { Time.new(s, precision: n) }
    end
    # it is for a String only
    assert_equal 2000, Time.new(2000, precision: 3).year
    assert_equal Time.now.year, Time.new(precision: 3).year
    assert_raise(ArgumentError) { Time.new(s, digits: 3) }
    assert_raise(ArgumentError) { Time.at(0, precision: 3) }
  end

  def test_nanoseconds
    t = Time.at(1, 123_456_789, :nsec)
    assert_equal [123_456_789, 123_456, 123_456_789], [t.nsec, t.usec, t.tv_nsec]
    # floored, as to_i and usec are
    t = Time.at(0, -1, :nsec)
    assert_equal [-1, 999_999, 999_999_999], [t.to_i, t.usec, t.nsec]
    assert_equal 1500, Time.at(0, 1.5).nsec
    assert_equal 1_500_000, Time.at(0, 1.5, :millisecond).nsec
    assert_equal 1, Time.at(0, 1.5, :nsec).nsec
    assert_equal 123_456, Time.utc(2000, 1, 1, 0, 0, 0, 123.456).nsec
    assert_equal 123_456_789, Time.new("2000-01-02 03:04:05.1234567899").nsec
    assert_equal 123_456_700, Time.new("2000-01-02 03:04:05.123456789", precision: 7).nsec
  end

  def test_nanoseconds_are_kept
    t = Time.at(1, 123_456_789, :nsec)
    assert_equal 123_456_789, Time.at(t).nsec
    assert_equal 123_456_789, t.dup.nsec
    assert_equal 123_456_789, t.getutc.nsec
    assert_equal 123_456_789, t.getlocal("+09:00").nsec
    assert_equal 123_456_789, (t + 1).nsec
    assert_equal 123_456_789, (t - 2).nsec
    assert_equal "1970-01-01 00:00:01.123456789 UTC", t.getutc.inspect
    assert_equal "1970-01-01 00:00:01.00000001 UTC", Time.at(1, 10, :nsec).getutc.inspect
    assert_equal "123456789", t.strftime("%N")
    assert_equal "1970-01-01T00:00:01.123456789Z", t.getutc.iso8601(9)
  end

  def test_nanoseconds_count_in_a_comparison
    a = Time.at(1, 1, :nsec)
    b = Time.at(1, 2, :nsec)
    assert_equal [-1, 1, 0], [a <=> b, b <=> a, a <=> Time.at(1, 1, :nsec)]
    assert_false a == b
    assert_false a.eql?(b)
    assert_true a.eql?(Time.at(1, 1, :nsec))
    assert_equal a.hash, Time.at(1, 1, :nsec).hash
    assert_false a.hash == b.hash
  end

  def test_nanoseconds_in_a_float
    assert_equal 1.123456789, Time.at(1, 123_456_789, :nsec).to_f
    assert_equal(-0.000000001, Time.at(0, -1, :nsec).to_f)
    a = Time.at(0, 1, :nsec)
    b = Time.at(86399, 999_999_999, :nsec)
    assert_equal 86399.999999998, b - a
    assert_equal(-86399.999999998, a - b)
    assert_equal 0.000000001, Time.at(0, 2, :nsec) - a
  end

  # a Float counts by its exact value, floored to the nanosecond
  def test_a_float_is_exact
    assert_equal 699_999_999, Time.at(1.7).nsec
    assert_equal 100_000_000, Time.at(0.1).nsec
    assert_equal 899_999_999, Time.at(-0.1).nsec
    assert_equal 248_999, Time.at(249 / 1000000.0).nsec
    assert_equal 699_999_999, (Time.at(0) + 0.7).nsec
    assert_equal 700_000_000, (Time.at(1) - 0.3).nsec
    assert_equal 699_999_999, Time.utc(2000, 1, 1, 0, 0, 1.7).nsec
    assert_equal 0, Time.at(1.0e-20).nsec
    assert_equal [-1, 999_999_999], [Time.at(-1.0e-20).to_i, Time.at(-1.0e-20).nsec]
  end

  def test_round_floor_ceil_to_the_nanosecond
    t = Time.at(1, 123_456_785, :nsec)
    assert_equal [123_456_790, 123_456_780, 123_456_790], [t.round(8).nsec, t.floor(8).nsec, t.ceil(8).nsec]
    assert_equal [123_456_785, 123_457_000], [t.round(9).nsec, t.round(6).nsec]
    t = Time.at(1, 999_999_999, :nsec).getlocal("+09:00").round
    assert_equal [2, 0, 32400], [t.to_i, t.nsec, t.utc_offset]
  end

  def test_nanoseconds_of_a_rational
    skip "no Rational in this build" unless Object.const_defined?(:Rational) && respond_to?(:Rational, true)
    assert_equal 333_333_333, Time.at(Rational(1, 3)).nsec
    assert_equal 666_666_666, (Time.at(1) - Rational(1, 3)).nsec
    assert_equal 333, Time.at(0, Rational(1, 3)).nsec
    assert_equal 999_999_999, Time.utc(2000, 1, 1, 0, 0, 0, Rational(999_999_999, 1000)).nsec
    assert_equal 1, Time.utc(2000, 1, 1, 0, 0, Rational(1, 1_000_000_000)).nsec
    t = Time.at(1, 123_456_789, :nsec)
    assert_equal Rational(1_123_456_789, 1_000_000_000), t.to_r
    assert_equal Rational(123_456_789, 1_000_000_000), t.subsec
  end

  # past the 292 years that 64 bits of nanoseconds have
  def test_nanoseconds_in_a_float_far_from_1970
    assert_equal 10000000000.000002, Time.at(10_000_000_000, 1_999, :nsec).to_f
    assert_equal(-9999999999.999998, Time.at(-10_000_000_000, 1_999, :nsec).to_f)
    assert_equal 10000000001.0, Time.at(10_000_000_001).to_f
  end

  # the two together are floored, not each
  def test_at_with_two_fractions
    assert_equal 0, Time.at(0.5e-9, -0.5, :nsec).nsec
    assert_equal 700_000_299, Time.at(1.7, 0.3).nsec
    assert_equal 700_299_999, Time.at(1.7, 0.3, :millisecond).nsec
  end

  def test_microseconds_replace_the_fraction_of_the_second
    t = Time.utc(2000, 1, 1, 0, 0, 0.6, 500000)
    assert_equal [946684800, 0, 500_000_000], [t.to_i, t.sec, t.nsec]
    t = Time.utc(2000, 1, 1, 0, 0, 0.999999999, 0.001)
    assert_equal [946684800, 0, 1], [t.to_i, t.sec, t.nsec]
    assert_equal 599_999_999, Time.utc(2000, 1, 1, 0, 0, 0.6, nil).nsec
  end

  def test_nanoseconds_at_the_first_time
    first = Time.at(-9_223_372_036_854, -775_808)
    t = Time.at(-9_223_372_036_854, -775_807.5) - 0.0000005
    assert_equal [-9_223_372_036_855, 224_192_000], [t.to_i, t.nsec]
    assert_true (first - Time.at(0, 1, :nsec)) < -9.2e12
  end

  # as far from UTC as it is told
  class FarZone
    def initialize(offset) = @offset = offset
    def utc_to_local(t) = t.to_i + @offset
    def local_to_utc(t) = t.to_i - @offset
  end

  def test_an_offset_of_a_day_or_more
    return unless RUBY_ENGINE == "mruby"
    assert_equal [86399, -86399], [Time.at(0, in: FarZone.new(86399)).utc_offset, Time.at(0, in: -86399).utc_offset]
    offsets = [86400, -86400, 0x3fff_ffff_ffff_ffff, 0x7fff_ffff_ffff_ffff]
    offsets.each do |offset|
      assert_raise(ArgumentError) { Time.at(0, in: offset) }
      assert_raise(ArgumentError) { Time.at(0, in: FarZone.new(offset)) }
      assert_raise(ArgumentError) { Time.new(1970, 1, 1, 0, 0, 0, FarZone.new(offset)) }
    end
  end

  def test_fields_past_the_last_and_the_first_time
    return unless RUBY_ENGINE == "mruby"
    assert_raise(RangeError) { Time.utc(300_000) }
    assert_raise(RangeError) { Time.utc(-300_000) }
    assert_raise(RangeError) { Time.new(300_000, 1, 1, 0, 0, 0, "+09:00") }
    assert_raise(RangeError) { Time.new(300_000, 1, 1, 0, 0, 0, SecondsZone.new) }
  end

  def test_a_zone_object_at_the_last_time
    return unless RUBY_ENGINE == "mruby"
    last = Time.at(9_223_372_036_854)
    t = last.getlocal(SecondsZone.new)
    assert_equal [last.to_i, 1800], [t.to_i, t.utc_offset]
  end

  def test_a_zone_object_at_the_first_time
    return unless RUBY_ENGINE == "mruby"
    first = Time.at(-9_223_372_036_854, -775_808)
    t = first.getlocal(AskedZone.new)
    assert_equal [first.to_i, 224_192, 0], [t.to_i, t.usec, t.utc_offset]
    assert_true t == first
    u = first.getutc
    # JavaScript's Date, which has the fields on wasm, starts later
    return if u.mday == 0
    t = Time.new(u.year, u.mon, u.mday, u.hour, u.min, u.sec + 0.5, AskedZone.new)
    assert_equal [first.to_i, 500_000], [t.to_i, t.usec]
    assert_raise(RangeError) { Time.new(u.year, u.mon, u.mday, u.hour, u.min, u.sec + 0.5, OneWayZone.new) }
  end
end
