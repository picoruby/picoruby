# picoruby-regexp-ext

This gem adds the Unicode parts of `Regexp` that a microcontroller build leaves out.
It works with picoruby-regexp on the mruby VM only.

Now it gives `\X`, the extended grapheme cluster of UAX #29.

```ruby
"e\u0301👨‍👩‍👧🇯🇵".scan(/\X/)   # => ["é", "👨‍👩‍👧", "🇯🇵"]
```

## Usage

Add the gem to the build config:

```ruby
conf.gem core: "picoruby-regexp-ext"
```

The host build (`build_config/default.rb`) has the gem.
Do not make the gem lazy.
A lazy gem starts at `require`, and `\X` needs the gem before that.

A build without this gem does not compile `\X`.
The pattern raises `RegexpError` ("unsupported escape").

## Behavior

- The cluster rules follow UAX #29 of Unicode 17.0.0, the version of CRuby 4.0.10.
- A pattern with `\X` runs on the backtracker of the engine, as a pattern with a backreference does.
- A lookbehind cannot hold `\X`, because a cluster has no bounded length.
- With the `n` option, a byte is one unit. Only CR LF makes a cluster of two bytes.
- A byte that does not start a valid UTF-8 sequence is a cluster of its own.
  CRuby raises `ArgumentError` on such a string.

## Tables

`tools/gen_tables.rb` generates these files from the Unicode Character Database:

- `src/grapheme_table.h`
- `test/grapheme_break_test.rb` (the cases of `GraphemeBreakTest.txt`)

Do not edit the files by hand.
To change the Unicode version, follow these steps:

1. Get these files of the version from `https://www.unicode.org/Public/<version>/ucd/` into one directory:
   - `auxiliary/GraphemeBreakProperty.txt`
   - `auxiliary/GraphemeBreakTest.txt`
   - `emoji/emoji-data.txt`
   - `DerivedCoreProperties.txt`
2. Run `ruby tools/gen_tables.rb <the directory>` with CRuby.
3. Commit the two files.

Use the Unicode version of CRuby (`RbConfig::CONFIG["UNICODE_VERSION"]`).
Then CRuby can check the expected values of the tests.
