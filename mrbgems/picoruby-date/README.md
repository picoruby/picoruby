# picoruby-date

`Date` and `DateTime`, as CRuby's `date`, for PicoRuby on the mruby VM.

```ruby
require 'date'

d = Date.new(2024, 1, 31)
d.wday               # => 3
(d >> 1).to_s        # => "2024-02-29"
(d + 30).to_s        # => "2024-03-01"
d - Date.new(2024, 1, 1)  # => (30/1)
d.strftime("%a %b %-d")   # => "Wed Jan 31"
d.jisx0301           # => "R06.01.31"
Time.now.to_date     # => today
```

## Time's parsers

Requiring `date` also gives Time the parsers of CRuby's `time.rb`:
`Time.parse`, `strptime`, `httpdate`, `rfc2822` (`rfc822`), `xmlschema`
(`iso8601`), `rfc3339` and `zone_offset`. `mrblib/time.rb` is the time gem's
file (0.5.0), copied as it is, over this gem's `Date._parse` and its
siblings. Their formatting counterparts (`Time#httpdate`...) are
picoruby-time's, so `require 'time'` alone has them; its `Time.parse` loads
`date` first. The one difference from CRuby that the time gem's own tests
find: a fraction of a second parsed into a Time is floored to the nanosecond,
not kept as a Rational.

## API

As CRuby's (date 3.x):

- `Date.new` (`civil`), `jd`, `ordinal`, `commercial`, `today`, and
  `valid_date?` (`valid_civil?`), `valid_jd?`, `valid_ordinal?`,
  `valid_commercial?`, `leap?` (`gregorian_leap?`), `julian_leap?`;
  `Date::Error` (an `ArgumentError`) for an invalid date
- `Date::Infinity`, a number past every date, or before them with a negative
  sign, to end a range with
- `jd`, `ajd`, `amjd`, `mjd`, `ld`, `day_fraction`, `year`, `mon` (`month`),
  `mday` (`day`), `wday`, `yday`, `cwday`, `cweek`, `cwyear`, `leap?`,
  `sunday?` ... `saturday?`
- `+` and `-` (days, or a fraction of a day, which the Date keeps as CRuby's
  does), a Date minus a Date (a Rational of days), `>>` and `<<` (months),
  `next_day`, `prev_day`, `next_month`, `prev_month`, `next_year`,
  `prev_year`, `succ` (`next`), `step`, `upto`, `downto`
- `<=>` (with `Comparable`), `==`, `===` (the same day), `eql?` and `hash`, so
  a Date is a Hash key
- `strftime` (Time's, from picoruby-time), `to_s` (`iso8601`, `xmlschema`),
  `rfc3339`, `rfc2822` (`rfc822`), `httpdate`, `jisx0301` (the Japanese
  era from 1873 on), `asctime` (`ctime`), `inspect`
- `to_date`, `to_time`, `Time#to_date`, `deconstruct_keys`, `marshal_dump`
  and `marshal_load`

## DateTime

A `Date` with a time of day and an offset from UTC, as CRuby's:

```ruby
t = DateTime.new(2024, 1, 15, 23, 30, 0, "+09:00")
t.to_s                  # => "2024-01-15T23:30:00+09:00"
t.offset                # => (3/8)
t.new_offset(0).to_s    # => "2024-01-15T14:30:00+00:00"
(t + Rational(1, 24)).to_s  # => "2024-01-16T00:30:00+09:00"
```

- `DateTime.new` (`civil`), `jd`, `ordinal`, `commercial`, `now`,
  `parse` and its families, `strptime`; the offset is a String
  (`"+09:00"`, `"JST"`) or a part of a day (`Rational(3, 8)`), and the last
  argument before it may have a fraction
- `hour`, `min` (`minute`), `sec` (`second`), `sec_fraction`,
  `offset`, `zone`, `new_offset`, and the readers of Date in the offset
- `+` and `>>`, `to_s`, `iso8601(n)` (`xmlschema`, `rfc3339`),
  `rfc2822`, `httpdate`, `jisx0301(n)`, `strftime`, `inspect`
- `to_date`, `to_time`, `Date#to_datetime`, `Time#to_datetime`

## Parsing

`Date._parse` reads a day of the week, a date and a time with a zone, each
of them optional, and answers the Hash CRuby's does. The dates are:

- `2024-01-15`, `2024-1-5`, `2024/1/5`, `2024.1.5`, `20240115`
- `15/1/2024`, `15.1.2024`, `15-1-2024`: the day first, also in `1/2/2024`
- `15 Jan 2024`, `15-Jan-2024`, `15th January, 2024`, `Jan 15, 2024`,
  `2024-Jan-15`, in any case; `15 Jan`, `Jan 15` (this year), `January 2024`
  and `January`
- `2024-W03-1`, `2024-W03` and `2024-015` (the day of the year), without a
  time

The times are `10:20`, `10:20:30`, `10:20:30.5`, `10:20 PM`, `10pm`, `10h` and
`10h 20m 30s`, after
the date (a space or `T` between them), before it, or within it as asctime
and date(1) write it (`Sun Jan 14 10:20:30 JST 2024`). `20240115T102030Z` and
`20240115102030` are read too. The zones are `Z`, `+09`, `+0900`, `+09:00`,
`GMT+9`, a military letter and the usual abbreviations (`JST`, `EST`, `CEST`
and others). As in CRuby, an unknown name has no offset, and a DateTime takes
it as UTC; names such as `Eastern Standard Time` are not known. After the
zone, its own offset (`JST +09:00`) and a comment (`GMT+0900 (JST)`, as
JavaScript writes) are skipped.

This is not the whole of CRuby's heuristic parser. For any other string, such
as `15`, `15Jan2024`, `24-01-15`, `15.1.24`, `H31.04.30` or one
with other words in it, `_parse` answers `{}`, and `Date.parse` raises
`Date::Error`.

`iso8601`, `rfc3339`, `xmlschema`, `rfc2822` (`rfc822`) and `httpdate`, and
their `_` forms, take their own format only. The ISO 8601 and XML Schema forms
that leave out the year (`--01-15`, `-W03-1`) are not supported, nor is
`Date.jisx0301`. `limit:` is the greatest length of the string, 128 by
default, as in CRuby.

`Date._strptime` and `Date.strptime` take the conversions of CRuby's strptime.

## Calendar

Dates are proleptic Gregorian. The start (calendar reform) arguments, such
as `Date::ITALY`, are accepted and ignored: `gregorian?` is true and
`julian?` false. A date before 1582-10-15 is therefore the one CRuby gives
with `Date::GREGORIAN` as the start, not with its default `Date::ITALY`,
which counts those dates in the Julian calendar.

## Build

The mruby VM only: it depends on picoruby-mruby, mruby-rational (fractions of
a day), mruby-bigint (their numerators and denominators), picoruby-time and
picoruby-regexp (parsing). The host build (`build_config/default.rb`) builds
it.
