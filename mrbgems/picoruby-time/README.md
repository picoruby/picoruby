# Time class for PicoRuby

## Timezone Support on RP2040 (newlib)

On RP2040 using newlib, `tzset()` supports only **fixed-offset POSIX-style TZ strings**.
Complex tzdata names or daylight saving rules are **not supported**.

**Format:** STDoffset and STDoffsetDST

- `STD` – standard timezone abbreviation (3+ characters, e.g., `JST`, `EST`, `UTC`)
- `offset` – UTC offset in hours (positive means behind UTC, negative means ahead, following POSIX rules)
- `DST` – optional, ignored by newlib

**Examples:**

- `JST-9` → UTC+9 (Japan Standard Time)
- `EST5` → UTC-5 (Eastern Standard Time)
- `PST8` → UTC-8 (Pacific Standard Time)
- `UTC0` → UTC+0

**Unsupported:**

- Region names: `Asia/Tokyo`, `Europe/London`, `UTC`
- Complex DST rules: `EST5EDT,M3.2.0/2,M11.1.0/2`

**Usage:**

```ruby
ENV["TZ"] = "JST-9"
```

A `Time` keeps nanoseconds; a finer fraction is floored, where CRuby keeps
it as a Rational. A Float counts by its exact value, as in CRuby:
`Time.at(1.7).nsec` is 699999999.

## UTC, offsets and zones

`Time.utc`/`Time.gm` build a UTC time and take microseconds as a seventh
argument, `Time.new` takes a seventh argument for the UTC offset
(`"+09:00"`, `"UTC"`, `"Z"` or seconds) or the same as `in:`, and parses
a String (`Time.new("2026-11-05 12:00:00.5 +09:00")`, `Time.new("2026")`)
with CRuby's grammar and errors. `precision:` limits how many digits of the
second's fraction it reads from the String. A Time
converts with `utc`/`gmtime` (in place), `getutc`/`getgm`, `localtime` and
`getlocal`. `utc?`, `utc_offset`, `zone`, `yday`, `dst?` and `to_a` report
the fields; `zone` is `"UTC"`, the platform's abbreviation for a local
time, or nil for a fixed offset. `Time.at` takes a Time, a Float or a second
argument in `:millisecond`, `:usec` or `:nsec`, and `in:` for the zone.

A local time that comes twice, where the clocks go back, is the later one, in
standard time. The form of `Time.local` with ten arguments, the order of
`to_a`, takes the first one if its ninth, `isdst`, is true. This is for POSIX
platforms: boards have no such change of the clocks, and on Windows the C
library decides and `isdst` is not used.

On the mruby VM the zone, in `Time.new`, `Time.at`, `Time.now`, `localtime`
and `getlocal`, can also be an object with `utc_to_local` and `local_to_utc`,
such as a `TZInfo::Timezone`. The Time keeps it: `zone` returns it, `+`, `-`
and `round` ask it for the offset again, and `dst?` and `strftime("%Z")` use
its `dst?` and `abbr` if it has them. On mruby/c only `localtime` and
`getlocal` take such an object, and the Time keeps just the offset.

On the mruby VM a number can be a Float, a Rational or an object with
`to_int`, also one that has it by `respond_to_missing?`, such as an
`ActiveSupport::Duration`. A UTC offset is a number of whole seconds: with a
fraction, which CRuby keeps, it is an ArgumentError.

`strftime` is written in
Ruby with CRuby's conversions and flags, so every target formats alike;
it is the `Time::Strftime` mixin, which a Date or DateTime with the same
field readers (`year` … `to_i`) can include. `iso8601`/`xmlschema`,
`round`, `floor`, `ceil`, `eql?`, `hash`, `day`, `month`, `nsec`,
`subsec`, `tv_sec`, `tv_usec`, `tv_nsec` and `ctime`/`asctime` come with it,
and `to_r` where the build has Rational.
