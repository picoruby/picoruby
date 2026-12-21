# picoruby-strscan

`StringScanner`, as CRuby's `strscan`, for PicoRuby and FemtoRuby.

```ruby
require 'strscan'

s = StringScanner.new("3 apples, 12 pears")
s.scan(/\d+/)        # => "3"
s.skip(/\s+/)        # => 1
s.scan(/\w+/)        # => "apples"
s.scan_until(/\d+/)  # => ", 12"
s.matched            # => "12"
s.pre_match          # => "3 apples, "
s.rest               # => " pears"
s.eos?               # => false
```

## API

As CRuby's (strscan 3.1):

- `scan`, `skip`, `match?`, `check` and `scan_full` match at the scan
  pointer; `scan_until`, `skip_until`, `exist?`, `check_until` and
  `search_full` anywhere after it. A pattern is a `Regexp` or a `String`.
- `getch`, `get_byte`, `scan_byte`, `peek`, `peek_byte`, `scan_integer`
  (base 10 or 16)
- `pos` (`pointer`) and `pos=`, `charpos`, `reset`, `terminate`, `unscan`,
  `eos?`, `rest`, `rest?`, `rest_size`, `beginning_of_line?` (`bol?`),
  `string`, `string=`, `concat` (`<<`)
- the last match: `matched?`, `matched`, `matched_size`, `pre_match`,
  `post_match`, `[]` (by number or name), `size`, `captures`, `values_at`,
  `named_captures`
- `StringScanner.new(string, fixed_anchor: false)`: without `fixed_anchor`
  a match runs on the String from the pointer on, so `\A` and `^` match at
  the pointer and a lookbehind sees nothing before it; with it, they see
  the whole String, as in CRuby.
- `StringScanner::Error`, which `unscan` raises when there is no match to
  undo.

The pointer and every offset are byte offsets, as in CRuby.

## Implementation

The class is Ruby over `Regexp#__smatch` of picoruby-regexp, which runs
the engine anchored at the pointer: a scan tries that position only and
does not search the rest of the String. A `String` pattern is compared at
the pointer, and found byte by byte by the `_until` family (C in
`src/strscan.c`), so it is found in binary data too.

On the mruby VM a scanner over a long String stays linear. On mruby/c a
match copies the whole String into its MatchData, so each successful
match there costs the length of the String.

The host build (`build_config/default.rb`) builds it. Another build names it
with `conf.gem core: "picoruby-strscan"`; it needs picoruby-regexp, so not
picoruby-wasm, whose `Regexp` is over the JavaScript one.
