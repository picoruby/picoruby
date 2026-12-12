# The expected values are CRuby's (time gem 0.5.0)
class TimeParseTest < Picotest::Test
  def test_httpdate
    t = Time.httpdate("Mon, 15 Jan 2024 10:20:30 GMT")
    assert_equal(1705314030, t.to_i)
    assert_true(t.utc?)
  end

  def test_rfc2822
    t = Time.rfc2822("Mon, 15 Jan 2024 19:20:30 +0900")
    assert_equal([1705314030, 32400], [t.to_i, t.utc_offset])
    assert_true(Time.rfc2822("Mon, 15 Jan 2024 10:20:30 -0000").utc?)
    assert_equal(1705314030, Time.rfc822("Mon, 15 Jan 2024 10:20:30 -0000").to_i)
  end

  def test_rfc3339_and_xmlschema
    t = Time.rfc3339("2024-01-15T19:20:30+09:00")
    assert_equal([1705314030, 32400], [t.to_i, t.utc_offset])
    t = Time.xmlschema("2024-01-15T10:20:30.5Z")
    assert_equal([1705314030, 500000, true], [t.to_i, t.usec, t.utc?])
    assert_equal(1705314030, Time.iso8601("2024-01-15T10:20:30Z").to_i)
  end

  def test_parse
    t = Time.parse("2024-01-15 19:20:30 +09:00")
    assert_equal([1705314030, 32400], [t.to_i, t.utc_offset])
    # now is taken as a local time, so a local now keeps the host TZ out
    t = Time.parse("10:20", Time.local(2024, 1, 15, 12))
    assert_equal([2024, 1, 15, 10, 20], [t.year, t.mon, t.day, t.hour, t.min])
  end

  def test_strptime
    t = Time.strptime("2024-01-15 19:20:30 +0900", "%Y-%m-%d %H:%M:%S %z")
    assert_equal([1705314030, 32400], [t.to_i, t.utc_offset])
    # %Q gives Date._strptime a Rational number of seconds
    t = Time.strptime("1700000000123", "%Q")
    assert_equal([1700000000, 123000], [t.to_i, t.usec])
  end

  def test_xmlschema_negative_year
    t = Time.xmlschema("-0001-01-01T00:00:00Z")
    assert_equal([-1, -62198755200, true], [t.year, t.to_i, t.utc?])
  end

  # Time.at takes a Rational, as Time.strptime passes one
  def test_at_rational
    assert_equal([1700000000, 123000], [Time.at(Rational(1700000000123, 1000)).to_i, Time.at(Rational(1700000000123, 1000)).usec])
    assert_equal([-1, 500000], [Time.at(Rational(-1, 2)).to_i, Time.at(Rational(-1, 2)).usec])
    assert_equal(750000, Time.at(Rational(3, 2), 250000).usec)
  end

  def test_zone_offset
    assert_equal(-18000, Time.zone_offset("EST"))   # from time.rb's table; a name like JST comes from the host zone
    assert_equal(32400, Time.zone_offset("+09:00"))
    assert_nil(Time.zone_offset("XYZ"))
    assert_true(Time.__send__(:zone_utc?, "Z"))
    assert_false(Time.__send__(:zone_utc?, "+00:00"))
    assert_false(Time.respond_to?(:zone_utc?))
  end

  # From CRuby's test/test_time.rb
  def test_httpdate_rfc850_and_asctime
    t = Time.utc(1994, 11, 6, 8, 49, 37)
    assert_equal(t, Time.httpdate("Sunday, 06-Nov-94 08:49:37 GMT"))
    assert_equal(t, Time.httpdate("Sun Nov  6 08:49:37 1994"))
    assert_equal(Time.utc(2007, 12, 23, 11, 22, 33), Time.httpdate("Sunday, 23-Dec-07 11:22:33 GMT"))
  end

  def test_parse_completion
    # a string without an offset parses to a local time, whatever now's zone
    now = Time.local(2001, 11, 29, 21, 26, 35)
    assert_equal(Time.local(2001, 11, 29, 21, 12), Time.parse("2001/11/29 21:12", now))
    assert_equal(Time.local(2001, 11, 29), Time.parse("11/29", now))
    assert_equal(Time.local(2001, 11, 29, 10, 22), Time.parse("10:22", now))
    assert_raise(ArgumentError) { Time.parse("foo", now) }
  end

  def test_parse_bc_and_offset_forms
    t = Time.at(-100000000000).utc
    assert_equal(t, Time.parse("1200-02-15 BC 14:13:20-00"))
    assert_equal(t, Time.parse("1200-02-15 BC 14:13:20-00:00"))
    assert_equal(t, Time.parse("1200-02-15 BC 14:13:20-00:00:00"))
    assert_equal(t, Time.parse("1200-02-15 BC 14:13:20", zone: "UTC"))
    assert_equal(t, Time.parse("1200-02-15 BC 15:13:20", zone: "+01:00").utc)
    assert_equal(t, Time.parse("1200-02-15 BC 15:13:20+01:00", zone: "UTC").utc)
  end

  # The stubs in picoruby-time hand off once this file has loaded: the
  # marker they look for is there, on Time's singleton class
  def test_stubs_see_picoruby_date
    assert_true(Time.singleton_class.const_defined?(:ZoneOffset, false))
    assert_nil(Time.__send__(:__require_date, :parse))
    assert_false(Time.respond_to?(:__require_date))
    # through a subclass too: the marker is on Time's singleton class, not the subclass's
    assert_nil(Class.new(Time).__send__(:__require_date, :parse))
  end

  def test_errors
    assert_raise(ArgumentError, 'not RFC 2616 compliant date: "garbage"') { Time.httpdate("garbage") }
    assert_raise(ArgumentError, 'not RFC 2822 compliant date: "garbage"') { Time.rfc2822("garbage") }
    assert_raise(ArgumentError, 'invalid rfc3339 format: "garbage"') { Time.rfc3339("garbage") }
    assert_raise(ArgumentError, 'invalid xmlschema format: "garbage"') { Time.xmlschema("garbage") }
    assert_raise(ArgumentError, 'no time information in "garbage"') { Time.parse("garbage") }
  end
end
