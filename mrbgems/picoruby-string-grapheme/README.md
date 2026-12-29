# picoruby-string-grapheme

This gem adds `String#grapheme_clusters` and `String#each_grapheme_cluster` on the mruby VM.

```ruby
"e\u0301👨‍👩‍👧x".grapheme_clusters   # => ["e\u0301", "👨‍👩‍👧", "x"]
```

Reline calls `grapheme_clusters` to find the width of a line and to move the cursor.

## Usage

Add the gem to the build config:

```ruby
conf.gem core: "picoruby-string-grapheme"
```

The gem needs picoruby-regexp-ext.
It uses the tables and the rules of that gem, the ones `\X` of `Regexp` uses.
The host build (`build_config/default.rb`) has both gems.

## Behavior

- A UTF-8 string splits into the extended grapheme clusters of UAX #29.
  The clusters are the same as the matches of `/\X/`.
- A binary string splits into bytes.
  CR LF also splits, as in CRuby.
  `/\X/n` keeps CR LF together, also as in CRuby.
- A byte that does not start a valid UTF-8 sequence is a cluster of its own.
- Each cluster keeps the encoding of the string.
- `each_grapheme_cluster` returns the string.
  Without a block, it returns an `Enumerator`.
