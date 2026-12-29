# picoruby-regexp-ext

This gem adds the Unicode parts of `Regexp` that a microcontroller build leaves out.
It works with picoruby-regexp on the mruby VM only.

It gives `\X`, the extended grapheme cluster of UAX #29, and `\p{...}` with a general category.

```ruby
"e\u0301👨‍👩‍👧🇯🇵".scan(/\X/)   # => ["é", "👨‍👩‍👧", "🇯🇵"]
"Ünï 1".scan(/\p{L}/)        # => ["Ü", "n", "ï"]
```

It also makes `\b` and `\B` take the letters beyond ASCII as part of a word, as in CRuby.
`\w` stays ASCII, as it is in CRuby too.

```ruby
"über".gsub(/\b[a-z]/) { |c| c.upcase }   # => "über", and "üBer" without this gem
```

## Usage

Add the gem to the build config:

```ruby
conf.gem core: "picoruby-regexp-ext"
```

The host build (`build_config/default.rb`) has the gem.
Do not make the gem lazy.
A lazy gem starts at `require`, and `\X` needs the gem before that.

A build without this gem does not compile `\X` or a general category.
The pattern raises `RegexpError` ("unsupported escape", "invalid character property name").
Without this gem, `\b` knows the ASCII word characters only.

## Behavior

- The cluster rules follow UAX #29 of Unicode 17.0.0, the version of CRuby 4.0.10.
- A pattern with `\X` runs on the backtracker of the engine, as a pattern with a backreference does.
- A lookbehind cannot hold `\X`, because a cluster has no bounded length.
- With the `n` option, a byte is one unit. Only CR LF makes a cluster of two bytes.
- A byte that does not start a valid UTF-8 sequence is a cluster of its own.
  CRuby raises `ArgumentError` on such a string.
- `\p{...}`, `\p{^...}` and `\P{...}` take a general category by its short or long name: `\p{Lu}`, `\p{Uppercase_Letter}`, `\p{M}`.
  Case, spaces, `_` and `-` in the name do not count.
- `Alphabetic`, `Lowercase`, `Uppercase`, `White_Space` and `Default_Ignorable_Code_Point` (`DI`) are the only other properties. There are no scripts and no blocks.
- The POSIX classes, `[[:alpha:]]` and `\p{Alpha}`, are of the Unicode characters: `[[:space:]]` matches U+3000. Without this gem they are ASCII.
- `\p{Punct}` does not match the nine ASCII symbols ``$+<=>^`|~``, which `[[:punct:]]` does, as in CRuby.
- With the `n` option, and in a binary String, the POSIX classes are ASCII. Such a pattern takes no other name, as in CRuby.

## Tables

`tools/gen_tables.rb` generates these files from the Unicode Character Database:

- `src/grapheme_table.h`
- `src/property_table.h`
- `test/grapheme_break_test.rb` (the cases of `GraphemeBreakTest.txt`)

Do not edit the files by hand.
To change the Unicode version, follow these steps:

1. Get these files of the version from `https://www.unicode.org/Public/<version>/ucd/` into one directory:
   - `auxiliary/GraphemeBreakProperty.txt`
   - `auxiliary/GraphemeBreakTest.txt`
   - `emoji/emoji-data.txt`
   - `DerivedCoreProperties.txt`
   - `extracted/DerivedGeneralCategory.txt`
2. Run `ruby tools/gen_tables.rb <the directory>` with CRuby.
3. Commit the three files.

Use the Unicode version of CRuby (`RbConfig::CONFIG["UNICODE_VERSION"]`).
Then CRuby can check the expected values of the tests.
