# The expected values are CRuby's (date 3.x)
class DateParseTest < Picotest::Test
  def test_parse_iso8601_with_time
    assert_equal({zone: "+09:00", hour: 10, min: 20, sec: 30, sec_fraction: Rational(1, 2),
                  year: 2024, mon: 1, mday: 15, offset: 32400},
                 Date._parse("2024-01-15T10:20:30.5+09:00"))
    assert_equal({zone: "UTC", hour: 10, min: 20, sec: 30, year: 2024, mon: 1, mday: 15, offset: 0},
                 Date._parse("2024-01-15 10:20:30 UTC"))
    assert_equal({zone: "Z", hour: 10, min: 20, year: 2024, mon: 1, mday: 15, offset: 0},
                 Date._parse("2024-01-15T10:20Z"))
  end

  def test_parse_compact_iso8601
    assert_equal({year: 2024, mon: 1, mday: 15, hour: 10, min: 20, sec: 30, zone: "Z", offset: 0},
                 Date._parse("20240115T102030Z"))
    assert_equal({year: 2024, mon: 1, mday: 15}, Date._parse("20240115"))
  end

  def test_parse_slashes_month_and_day
    assert_equal({mon: 11, mday: 29}, Date._parse("11/29"))
    assert_equal({mon: 1, mday: 2}, Date._parse("1/2"))
    assert_equal({year: 2001, mon: 11}, Date._parse("2001/11"))
    assert_equal({year: 2001, mon: 11}, Date._parse("11/2001"))
    assert_equal({year: 2002, mday: 2001}, Date._parse("2001/2002"))
  end

  def test_parse_bc
    assert_equal({year: -1199, mon: 2, mday: 15}, Date._parse("1200-02-15 BC"))
    assert_equal({hour: 14, min: 13, sec: 20, year: -1199, mon: 2, mday: 15}, Date._parse("1200-02-15 BC 14:13:20"))
    assert_equal({year: -1199, mon: 2, mday: 15}, Date._parse("15 Feb 1200 BC"))
    assert_equal({year: -1199, mon: 2, mday: 15}, Date._parse("Feb 15 1200 B.C."))
    assert_equal({year: -1199, mon: 2, mday: 15}, Date._parse("BC 1200-02-15"))
    assert_equal({year: -1199, mon: 2, mday: 15}, Date._parse("1200-02-15 bc."))
    assert_equal({year: -2000, mon: 11}, Date._parse("2001/11 BC"))
    assert_equal({cwyear: -2023, cweek: 1, cwday: 1}, Date._parse("2024-W01-1 BC"))
    # the era flips the year before a two-digit one is completed
    assert_equal({year: -49, mon: 1, mday: 1}, Date._parse("Jan 1 50 BC"))
    assert_equal({year: 2001, mon: 1, mday: 1}, Date._parse("Jan 1 0 BC"))
    assert_equal({year: 2000, mon: 1, mday: 1}, Date._parse("Jan 1 1 BC"))
    assert_equal({year: 0, mon: 1, mday: 1}, Date._parse("Jan 1 0001 BC"))
  end

  def test_parse_slashes
    assert_equal({year: 2024, mon: 1, mday: 15}, Date._parse("2024/01/15"))
    assert_equal({zone: "JST", hour: 10, min: 20, year: 2024, mon: 1, mday: 5, offset: 32400},
                 Date._parse("2024/1/5 10:20 JST"))
  end

  def test_parse_rfc2822
    assert_equal({wday: 1, zone: "GMT", hour: 10, min: 20, sec: 30, year: 2024, mon: 1, mday: 15, offset: 0},
                 Date._parse("Mon, 15 Jan 2024 10:20:30 GMT"))
    assert_equal({wday: 2, zone: "+0900", hour: 10, min: 20, sec: 30, year: 2024, mon: 1, mday: 16, offset: 32400},
                 Date._parse("Tue, 16 Jan 24 10:20:30 +0900"))
  end

  def test_parse_month_names
    assert_equal({year: 2024, mon: 1, mday: 15}, Date._parse("Jan 15, 2024"))
    assert_equal({year: 2024, mon: 1, mday: 15}, Date._parse("15 Jan 2024"))
    assert_equal({year: 2024, mon: 1, mday: 15}, Date._parse(" jan 15, 2024 "))
  end

  def test_parse_asctime_and_a_time
    assert_equal({wday: 0, hour: 10, min: 20, sec: 30, year: 2024, mon: 1, mday: 14},
                 Date._parse("Sun Jan 14 10:20:30 2024"))
    assert_equal({hour: 10, min: 20, sec: 30}, Date._parse("10:20:30"))
    assert_equal({hour: 10, min: 20}, Date._parse("10:20"))
  end

  # as JavaScript's Date#toString writes it
  def test_parse_comment_after_the_zone
    h = {wday: 1, hour: 1, min: 2, sec: 3, zone: "GMT-0700", offset: -25200, year: 2012, mon: 5, mday: 28}
    assert_equal(h, Date._parse("Mon May 28 2012 01:02:03 GMT-0700 (PDT)"))
    assert_equal(h, Date._parse("Mon May 28 2012 01:02:03 GMT-0700 (Pacific Daylight Time)"))
    assert_equal(h, Date._parse("Mon May 28 2012 01:02:03 GMT-0700 (北米太平洋夏時間)"))
    # CRuby takes this one for a day of the week
    assert_equal({}, Date._parse("2012-05-28 10:20 +0900 (Mon)"))
  end

  # as Rails' TimeWithZone#inspect writes it
  def test_parse_zone_name_with_its_offset
    h = {wday: 5, hour: 19, min: 0, sec: 0, zone: "EST", offset: -18000, year: 1999, mon: 12, mday: 31}
    assert_equal(h, Date._parse("Fri, 31 Dec 1999 19:00:00 EST -05:00"))
    assert_equal(h, Date._parse("Fri, 31 Dec 1999 19:00:00 EST -0500"))
    # another offset than that of the name
    assert_equal({}, Date._parse("1999-12-31 19:00:00 EST -06:00"))
    assert_equal({}, Date._parse("1999-12-31 19:00:00 FOO -05:00"))
    # neither is an offset
    assert_equal({}, Date._parse("1999-12-31 19:00:00 FOO -24:00"))
  end

  def test_parse_year_month_name_and_day
    h = {year: 2012, mon: 5, mday: 28}
    ["2012-May-28", "2012 May 28th", "2012/may/28", "May-28-2012", "May/28/2012", "28/May/2012"].each do |s|
      assert_equal(h, Date._parse(s))
    end
    assert_equal({hour: 10, min: 20, year: 2012, mon: 5, mday: 28}, Date._parse("2012-May-28 10:20"))
    assert_equal({year: 2012, mon: 5}, Date._parse("May-2012"))
    assert_equal({}, Date._parse("2012-Foo-28"))
  end

  def test_parse_day_month_and_year_in_numbers
    h = {year: 2012, mon: 5, mday: 28}
    ["28/5/2012", "28.05.2012", "28. 5. 2012", "28. 5.2012", "28.5. 2012", "28-5-2012",
     "2012.5.28", "2012. 5. 28"].each do |s|
      assert_equal(h, Date._parse(s))
    end
    # the day is first whatever the numbers are
    assert_equal({year: 2012, mon: 28, mday: 5}, Date._parse("5/28/2012"))
    assert_equal({year: -2011, mon: 5, mday: 28}, Date._parse("28.5.2012 BC"))
    assert_equal({hour: 10, min: 20, year: 2012, mon: 5, mday: 28}, Date._parse("28.05.2012, 10:20"))
    # which of these is the year is a guess
    assert_equal({}, Date._parse("28.5.12"))
    assert_equal({}, Date._parse("28.5/2012"))
  end

  def test_parse_month_name_alone
    assert_equal({mon: 2}, Date._parse("Feb"))
    assert_equal({mon: 9}, Date._parse("sept."))
    assert_equal({hour: 10, min: 20, mon: 2}, Date._parse("February 10:20"))
    assert_equal({}, Date._parse("Marching"))
  end

  def test_parse_hours_with_h
    assert_equal({hour: 10}, Date._parse("10h"))
    assert_equal({hour: 10, min: 20}, Date._parse("10h20"))
    assert_equal({hour: 10, min: 20, sec: 30}, Date._parse("10h 20m 30s"))
    assert_equal({hour: 22, min: 20}, Date._parse("10h 20m pm"))
    assert_equal({hour: 10, min: 20, zone: "JST", offset: 32400, year: 2012, mon: 5, mday: 28},
                 Date._parse("2012-05-28 10h 20m JST"))
    assert_equal({hour: 10, min: 20, zone: "+09:00", offset: 32400}, Date._parse("10h 20m +09:00"))
    assert_equal({hour: 10, min: 20, zone: "H", offset: 28800}, Date._parse("10:20 H"))
    # the numbers of a date after it are no minutes
    assert_equal({hour: 10, year: 2012, mon: 5, mday: 28}, Date._parse("10h 28/5/2012"))
    assert_equal({hour: 10, year: 2012, mon: 5, mday: 28}, Date._parse("10h 28 May 2012"))
    assert_equal({}, Date._parse("10 hello"))
    assert_equal({}, Date._parse("10h 30s"))
  end

  def test_parse_of_something_else
    assert_equal({}, Date._parse("nonsense"))
    assert_raise(Date::Error) { Date.parse("nonsense") }
    assert_raise(Date::Error) { Date.parse("2024") }
    assert_raise(Date::Error) { Date.parse("2024-01") }
  end

  def test_iso8601_and_strptime
    assert_equal("2024-01-15", Date.parse("2024-01-15").to_s)
    assert_equal({mday: 15, year: 2024, mon: 1}, Date._iso8601("2024-01-15"))
    assert_equal("2024-01-15", Date.strptime("2024/01/15", "%Y/%m/%d").to_s)
    assert_equal({mday: 15, mon: 1}, Date._strptime("15 Jan", "%d %b"))
  end

  # seconds since the epoch are UTC, whatever the local zone
  def test_strptime_seconds
    assert_equal("2023-11-14", Date.strptime("1700000000", "%s").to_s)
    assert_equal("1970-01-01", Date.strptime("0", "%s").to_s)
  end

  # [string, year, mon, mday, hour, min, sec, offset]
  def test_parse_common_forms
    [["2024-01-15 10:20:30+09", 2024, 1, 15, 10, 20, 30, 32400],
     ["2024-01-15 10:20:30 JST", 2024, 1, 15, 10, 20, 30, 32400],
     ["2024-01-15 10:20:30 +09:00:30", 2024, 1, 15, 10, 20, 30, 32430],
     ["2024-01-15 10:20:30 XYZ", 2024, 1, 15, 10, 20, 30, nil],
     ["2024-1-5", 2024, 1, 5, nil, nil, nil, nil],
     ["2024-01-15 1:02:03", 2024, 1, 15, 1, 2, 3, nil],
     ["20240115102030", 2024, 1, 15, 10, 20, 30, nil],
     ["20240115 10:20:30", 2024, 1, 15, 10, 20, 30, nil],
     ["15-Jan-2024", 2024, 1, 15, nil, nil, nil, nil],
     ["Jan 15", nil, 1, 15, nil, nil, nil, nil],
     ["15 Jan", nil, 1, 15, nil, nil, nil, nil],
     ["January 2024", 2024, 1, nil, nil, nil, nil, nil],
     ["Jan 15 2024 10:20 PM", 2024, 1, 15, 22, 20, nil, nil],
     ["Jan 15 2024 10pm", 2024, 1, 15, 22, nil, nil, nil],
     ["Sun Jan 14 10:20:30 JST 2024", 2024, 1, 14, 10, 20, 30, 32400],
     ["10:20 JST 2024-01-15", 2024, 1, 15, 10, 20, nil, 32400]].each do |s, *parts|
      h = Date._parse(s)
      assert_equal([s] + parts, [s, h[:year], h[:mon], h[:mday], h[:hour], h[:min], h[:sec], h[:offset]])
    end
    assert_equal({cwyear: 2024, cweek: 3, cwday: 1}, Date._parse("2024-W03-1"))
    assert_equal({year: 2024, yday: 15}, Date._parse("2024-015"))
    assert_equal({wday: 1}, Date._parse("Mon"))
    assert_equal({year: 24, mon: 1, mday: 15}, Date._parse("15 Jan 24", false))
  end

  def test_parse_of_a_part
    assert_equal("#{Date.today.year}-01-15", Date.parse("Jan 15").to_s)
    assert_equal("2024-01-01", Date.parse("January 2024").to_s)
    assert_equal("2024-01-15", Date.parse("2024-W03-1").to_s)
    assert_equal(1, Date.parse("Mon").wday)
    assert_raise(Date::Error) { Date.parse("10:20") }
    assert_raise(Date::Error) { Date.parse("Foo 15, 2024") }
    assert_raise(Date::Error) { Date.parse("2024-13-45") }
  end

  def test_argument_types
    assert_raise(TypeError) { Date.parse(nil) }
    assert_raise(TypeError) { Date.parse(20240115) }
    assert_raise(TypeError) { Date.strptime(nil, "%Y") }
    assert_raise(ArgumentError, "string length (129) exceeds the limit 128") { Date.parse("1" * 129) }
    assert_raise(ArgumentError, "string length (10) exceeds the limit 5") { Date.iso8601("2024-01-15", limit: 5) }
    assert_equal({}, Date._iso8601(nil))
  end

  def test_iso8601_alone
    assert_equal("2024-01-15", Date.iso8601("2024-W03-1").to_s)
    assert_equal("2024-01-15", Date.iso8601("2024-015").to_s)
    assert_equal("2024-01-15", Date.iso8601("20240115T102030,5Z").to_s)
    assert_equal({year: 2024, mon: 1}, Date._iso8601("2024-01"))
    ["Jan 15, 2024", "2024-1-5", "2024-01-15 10:20:30", "2024-01-15T10:20:30+9"].each do |s|
      assert_equal({}, Date._iso8601(s))
      assert_raise(Date::Error) { Date.iso8601(s) }
    end
  end

  def test_rfc3339_and_xmlschema_alone
    assert_equal({year: 2024, mon: 1, mday: 15, hour: 10, min: 20, sec: 30, sec_fraction: Rational(1, 2),
                  zone: "+09:00", offset: 32400}, Date._rfc3339("2024-01-15 10:20:30.5+09:00"))
    assert_raise(Date::Error) { Date.rfc3339("2024-01-15") }
    assert_raise(Date::Error) { Date.rfc3339("2024-01-15T10:20:30+0900") }
    assert_equal({year: 2024, mon: 1, mday: 15, zone: "+09:00", offset: 32400}, Date._xmlschema("2024-01-15+09:00"))
    assert_equal({}, Date._xmlschema("2024-01-15T10:20"))
  end

  def test_rfc2822_and_httpdate_alone
    assert_equal({mday: 15, mon: 1, year: 1950, hour: 10, min: 20, zone: "EST", offset: -18000},
                 Date._rfc2822("15 Jan 50 10:20 EST"))
    assert_raise(Date::Error) { Date.rfc2822("2024-01-15") }
    assert_equal({}, Date._rfc2822("Mon, 15 January 2024 10:20:30 GMT"))
    gmt = {wday: 1, mday: 15, mon: 1, year: 2024, hour: 10, min: 20, sec: 30, zone: "GMT", offset: 0}
    assert_equal(gmt, Date._httpdate("Mon, 15 Jan 2024 10:20:30 GMT"))
    assert_equal(gmt, Date._httpdate("Monday, 15-Jan-24 10:20:30 GMT"))
    assert_equal("2024-01-15", Date.httpdate("Mon Jan 15 10:20:30 2024").to_s)
    assert_equal({}, Date._httpdate("2024-01-15"))
    assert_equal({}, Date._httpdate("Mon, 15 Jan 2024 10:20:30 JST"))
  end

  def test_strptime_without_separators
    assert_equal("2024-01-15", Date.strptime("20240115", "%Y%m%d").to_s)
    assert_equal("2024-01-15", Date.strptime("2024015", "%Y%j").to_s)
    assert_equal({year: 2024, mon: 1, mday: 15, hour: 10, min: 20, sec: 30},
                 Date._strptime("20240115102030", "%Y%m%d%H%M%S"))
    assert_equal(12024, Date._strptime("12024", "%Y")[:year])
  end

  def test_strptime_weeks
    assert_equal("2024-03-11", Date.strptime("2024 10 1", "%Y %U %w").to_s)
    assert_equal("2024-03-04", Date.strptime("2024 10 1", "%Y %W %u").to_s)
    assert_equal("2024-01-15", Date.strptime("2024-W03-1", "%G-W%V-%u").to_s)
    assert_raise(Date::Error) { Date.strptime("2024 0 0", "%Y %U %w") }
  end

  def test_strptime_ranges_and_names
    [["2024-13-15", "%Y-%m-%d"], ["25:00", "%H:%M"], ["10:60", "%H:%M"], ["13", "%I"], ["367", "%j"],
     ["Janx 15 2024", "%b %d %Y"], ["Foo 15", "%a %d"], ["5", "%-d"]].each do |s, fmt|
      assert_nil(Date._strptime(s, fmt))
      assert_raise(Date::Error) { Date.strptime(s, fmt) }
    end
  end

  def test_strptime_conversions
    c = {wday: 1, mon: 1, mday: 15, hour: 10, min: 20, sec: 30, year: 2024}
    assert_equal(c, Date._strptime("Mon Jan 15 10:20:30 2024", "%c"))
    assert_equal({mday: 15, mon: 1, year: 2024}, Date._strptime("15-Jan-2024", "%v"))
    assert_equal({hour: 22, min: 20, sec: 30}, Date._strptime("10:20:30 PM", "%r"))
    assert_equal({mon: 1, mday: 15, year: 2024}, Date._strptime("01/15/24", "%Ex"))
    assert_equal({seconds: Rational(1700000000123, 1000)}, Date._strptime("1700000000123", "%Q"))
    assert_equal({zone: "+09:00:30", offset: 32430}, Date._strptime("+09:00:30", "%z"))
    assert_equal({zone: "+09", offset: 32400}, Date._strptime("+09", "%z"))
    h = Date._strptime("Mon Jan 15 10:20:30 JST 2024", "%+")
    assert_equal(["JST", 32400, 2024], [h[:zone], h[:offset], h[:year]])
    assert_equal({year: 2024, mon: 1, mday: 15, leftover: "x"}, Date._strptime("2024-01-15x", "%F"))
  end
end
