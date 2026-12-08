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

## API

As CRuby's (date 3.x):

- `Date.new` (`civil`), `jd`, `ordinal`, `commercial`, `today`, and
  `valid_date?` (`valid_civil?`), `valid_jd?`, `valid_ordinal?`,
  `valid_commercial?`, `leap?` (`gregorian_leap?`), `julian_leap?`;
  `Date::Error` (an `ArgumentError`) for an invalid date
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

`Date::Infinity` is not supported.

## Calendar

Dates are proleptic Gregorian. The start (calendar reform) arguments, such
as `Date::ITALY`, are accepted and ignored: `gregorian?` is true and
`julian?` false. A date before 1582-10-15 is therefore the one CRuby gives
with `Date::GREGORIAN` as the start, not with its default `Date::ITALY`,
which counts those dates in the Julian calendar.

## Build

The mruby VM only: it depends on picoruby-mruby, mruby-rational (fractions of
a day), mruby-bigint (their numerators and denominators) and picoruby-time.
`build_config/host-full.rb` builds it.
