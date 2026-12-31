# picoruby-regexp

Regular expressions for PicoRuby and FemtoRuby. The regex engine is two files,
`lib/regex_engine.c` and `lib/regex_engine.h`. The bindings for mruby and
mruby/c live in `src/`.

## The engine

The engine compiles a pattern to a small program. A Pike VM (a Thompson NFA
simulation that carries capture positions) runs the program.

- A match costs O(input x program) time. A pattern such as `(a*)*b` runs in
  linear time.
- The VM does not allocate, and recurses only to test a lookaround, at most
  4 levels deep. Each `Regexp` holds one scratch block, sized at compile time.
  A pattern with a backreference runs on a backtracker instead, whose stack
  comes from the heap during the search (see below).
- The compiler grows its buffers with the pattern. `/a/` compiles in about 1 KB
  of temporary heap.
- Text is UTF-8. `.` and a class consume one character. `MatchData#begin`,
  `MatchData#end`, `Regexp#=~` and the `pos` argument count characters.
- Lookahead and lookbehind (`(?=...)`, `(?!...)`, `(?<=...)`, `(?<!...)`)
  run their body as a sub-match at the current position, on a scratch level
  of their own. A lookbehind scans back at most the bounded length of its
  body. A lookahead body may scan to the end of the subject, so a pattern
  with lookahead can cost O(input) per position in the worst case; nothing
  else leaves linear time.

## API

| Class | Methods |
|-------|---------|
| `Regexp` (class) | `compile(pattern, options = nil, encoding = nil)` (what a literal evaluates to: one frozen Regexp per pattern, see Allocation), `new` (the same, but a fresh unfrozen Regexp each time), `escape(str)`, `quote` (the same), `union(*patterns)`, `last_match(n = nil)` |
| `Regexp` | `match(str, pos = 0)`, `match?(str, pos = 0)`, `===`, `=~`, `==`, `eql?`, `hash`, `source`, `to_s`, `inspect`, `casefold?`, `options`, `names`, `named_captures` |
| `MatchData` | `[]`, `to_a`, `captures`, `values_at`, `length`, `size`, `string`, `regexp`, `pre_match`, `post_match`, `begin(n)`, `end(n)`, `offset(n)`, `byteoffset(n)`, `names`, `named_captures`, `deconstruct`, `deconstruct_keys`, `to_s`, `inspect` |
| `String` | `match(pattern, pos = 0)`, `match?(pattern, pos = 0)`, `=~`, `sub`, `sub!`, `gsub`, `gsub!`, `scan`, `split`, `index`, `rindex`, `[]`, `[]=`, `slice`, `slice!`, `partition`, `rpartition`, `start_with?` |
| globals | `$~`, `$&`, `$1` to `$9`, `` $` ``, `$'`, `$+` |

`options` is a String of letters (`"im"`) or an Integer built from
`Regexp::IGNORECASE`, `Regexp::EXTENDED` and `Regexp::MULTILINE`. The
encoding flags of a literal (`/a/n`, `/a/u`) arrive as letters too: `n`
sets `Regexp::NOENCODING` and `e`, `s`, `u` set `Regexp::FIXEDENCODING`,
which `options` and (for `n`) `inspect` report. The `encoding` argument is
accepted and ignored.

Text is UTF-8, and a match reads its subject by character, except by byte:
a binary subject (`String#b`) is matched one byte at a time, whichever the
regexp, and so is any subject of an `n` regexp, or of a regexp made from a
binary pattern String, whose pattern spells a byte past 0x7F (`\xHH` and
`\ooo` are that byte there). A match by byte reports byte offsets from
`begin`, `end`, `pre_match`, `=~`, `index` and the rest, which is what
CRuby reports for a binary string. Two pairings raise
`Encoding::CompatibilityError`, as in CRuby: an `n` regexp whose pattern
spells a byte past 0x7F against a UTF-8 string holding one, and a UTF-8
regexp spelling a character past 0x7F against a binary string holding a
byte past 0x7F. A pattern that spells nothing past 0x7F reads the same
either way and matches either kind of string as that string is read: an
all-ASCII `n` regexp matches a UTF-8 string by character.

The `String` methods take a Regexp or a String as the pattern. `match`,
`match?` and `=~` compile a String pattern as a regular expression. `sub`,
`gsub`, `scan` and `split` take a String pattern as literal text, as CRuby
does. `split` with a String or nil pattern keeps the VM's own behavior.

`sub` and `gsub` take a replacement String, a Hash or a block. A replacement
String expands `\0`, `\&`, `\1` to `\9`, `\k<name>` and `\\`. The block receives the
matched text. The receiver must not change while the block runs, or the
method raises `RuntimeError`. `gsub` without a replacement and without a
block raises `ArgumentError`; it does not return an Enumerator.

`scan` returns the matched texts, or Arrays of the groups when the pattern has
groups. `split` puts the groups of each match into the result, drops trailing
empty pieces when `limit` is 0 and keeps them when `limit` is negative.

The block forms, and `sub`/`gsub` with a Hash, run in Ruby
(`mrblib/regexp.rb`) over byte offsets that the C side reports. On mruby/c
that is because C code cannot call a block there. On the mruby VM the C
method runs the Ruby loop on its own frame, so the block runs in the same VM
loop as the caller with no C frame between it and the task that called: a
task may sleep, pass or be switched inside the block. Everything else runs
in C on both VMs.

`index`, `rindex`, `[]`, `[]=`, `slice`, `slice!`, `partition`, `rpartition` and
`start_with?` take a Regexp.
With any other argument they behave as the VM's own methods do. On mruby/c
`rindex`, `partition` and `rpartition` are new, for a String pattern too.
`str[re, n]` and `str[re, n] = value` take a group number or name.

`MatchData#[]`, `begin`, `end`, `offset` and `byteoffset` take a group number
or a group name as a String or Symbol. A name shared by several groups stands for
the last of them that took part in the match.

`Regexp.union` joins Strings as literal text and Regexps as the inline option
groups `Regexp#to_s` writes, so each keeps its own options. One Regexp alone is
returned as it is, one Symbol alone stands for its name, and with no pattern the
result never matches.

`$~` holds the MatchData of the last match, or nil after a failed match. It is
set by `Regexp#match`, `=~` and `===`, and by the `String` methods above.
`match?` leaves it alone. `$&`, `$1` to `$9`, `` $` ``, `$'` and `$+` read it.
On the mruby VM `$~` belongs to the method scope, as in CRuby: a match made
inside a method is not seen by its caller, a block shares the scope it was
written in, and `Regexp.last_match` reads the calling scope. On mruby/c `$~`
is one global variable for the whole program.

On the mruby VM, `match` with a block answers what the block returns for the
MatchData, or nil without calling it when nothing matched, and the block of
`Enumerable#grep` sees `$~` of its element. `any?`, `all?`, `none?` and
`one?` with a Regexp do not set the `$~` of their caller, and neither do
`grep_v` with a block and `grep` of a lazy enumerator; in CRuby they do.

A pattern the engine does not accept raises `RegexpError`. The message names
the reason and the byte offset in the pattern.

## Syntax

| Syntax | Meaning |
|--------|---------|
| `.` | Any character. A newline only with `m` |
| `[...]`, `[^...]` | Class and negated class. Ranges span code points, so `[あ-ん]` works |
| `[a-z&&[^aeiou]]`, `[a[0-9]]` | Intersection with `&&`, and a class inside a class, as in Onigmo |
| `\d` `\w` `\s` `\h` `\D` `\W` `\S` `\H` | ASCII digit, word, space and hex-digit classes and their negations, in a class too |
| `[[:alpha:]]`, `[[:^alpha:]]` and the other POSIX classes | ASCII, and the Unicode characters too with picoruby-regexp-ext in the build |
| `\xHH` `\uHHHH` `\u{H...}` `\0` `\177` | A character by its code. From `\x80` and `\200` up, the bytes of a UTF-8 character: `\xC3\xA9` and `\303\251` are `é` |
| `\n` `\t` `\r` `\f` `\v` `\e` `\0` | Control characters |
| `\b` `\B` | Word boundary and its negation. A word is of ASCII characters, and of the Unicode ones too with picoruby-regexp-ext in the build |
| `\K` | Keep: the match starts here, and what comes before only has to be there |
| `\.` and other escaped punctuation | The literal character |
| `*` `+` `?` `{n}` `{n,}` `{n,m}` `{,m}` | Greedy repetition. `n` and `m` go up to 256 |
| `*?` `+?` `??` `{n,m}?` | Lazy repetition |
| `*+` `++` `?+` | Possessive repetition. `{n,m}+` is `(?:...{n,m})+`, as in Ruby |
| `(...)` | Capture group. Up to 15 groups, or what the build sets with `REGEX_MAX_GROUPS` (at most 64, group 0 included) |
| `(?<name>...)` `(?'name'...)` | Named capture group. With a named group in the pattern, plain `(...)` do not capture, as in CRuby |
| `(?:...)` | Group without capture |
| `(?>...)` | Atomic group, taken as `(?:...)` |
| `(?#...)` | Comment |
| `\1` to `\9`, `\k<name>` `\k'name'` `\k<n>` `\k<-n>` | Backreference. A pattern with one runs on a backtracker |
| `\g<name>` `\g<n>` `\g<-n>` `\g<0>` | Subexpression call, recursive ones too |
| `(?i:...)` `(?-i:...)` `(?i)` | Options for the body, or for the rest of the enclosing group, including the alternatives after it (`a(?i)b\|c` is `a(?i:b\|c)`). `i`, `m` and `x` |
| `(?=...)` `(?!...)` | Lookahead and negative lookahead |
| `(?<=...)` `(?<!...)` | Lookbehind and negative lookbehind. The body must have a bounded length; it may be an alternation of different lengths |
| `\|` | Alternation. The earlier alternative wins at the same position |
| `^` `$` `\A` `\z` `\Z` | Start and end of the string |

## Options

| Option | Effect |
|--------|--------|
| `i` | Case folding for ASCII letters only |
| `m` | `.` also matches a newline |
| `x` | Whitespace, and `#` to the end of the line, are not part of the pattern outside a class |
| `n` | The pattern is read by byte (`\xHH` and `\ooo` are that byte, so is a `\u` below 0x80, and a `\u` from 0x80 up is an error), and when it spells a byte past 0x7F, so is any subject it is matched against; `Regexp::NOENCODING` in `options` |
| `e`, `s`, `u` | Recorded in `options` as `Regexp::FIXEDENCODING`; nothing else changes |

## Differences from CRuby

- An all-ASCII `n` regexp matches a UTF-8 string by character without a
  warning (CRuby warns "historical binary regexp match").
- `Regexp.union` with an `n` regexp or a binary String that spells a byte
  past 0x7F among its patterns is an `n` regexp. CRuby gives the union a
  BINARY encoding and `FIXEDENCODING` instead. When another pattern has a
  character past 0x7F, CRuby raises `ArgumentError` ("incompatible
  encodings"). Here the union reads that character as its UTF-8 bytes.
- An `n` regexp reads a byte past 0x7F that its pattern holds as itself
  (not as `\xHH`) as that byte. CRuby raises `RegexpError` for it ("/.../n
  has a non escaped non ASCII character") unless the pattern String is
  binary. Write `\xHH` to keep the pattern portable.
- mruby/c has no binary Strings, so there a subject is never read by byte
  on its own account: only an `n` regexp (or a copy of one) matches by
  byte, and a build without `Encoding` raises `ArgumentError` where
  `Encoding::CompatibilityError` is meant.
- With a `\K`, `=~` returns where the match starts, as `begin(0)` and `index`
  do. CRuby's `=~` returns where the pattern began to match.
- A `\K` in a lookbehind does nothing. In CRuby it moves the start of the match
  when that is behind the place where the pattern began to match, as in
  `/..(?<=\Ka)/`.
- `i` folds ASCII letters only. `/é/i` does not match `É`.
- POSIX classes, and `\p{...}` with their names, are ASCII in a build
  without picoruby-regexp-ext: `[[:alpha:]]` and `\p{Alpha}` do not match
  `é`. The Unicode general categories, as `\p{L}` and `\p{Mn}`, need that gem.
- Matching takes time linear in the subject, but for a pattern with a
  backreference: that one runs on a backtracker, which can take far longer.
  It raises `RegexpError` after `REGEX_BT_MAX_STEPS` steps (10,000,000 unless
  the build sets it; 1,000,000 in the r2p2 builds), or when its stack passes
  `REGEX_BT_MAX_STACK` entries of 12 bytes (1,048,576; 1,024 on RP2040 and
  4,096 on RP2350).
- A possessive repeat of more than one character, and an atomic group, are
  taken as the greedy repeat and a plain group: where CRuby finds no match
  because they keep what they took, as in `/(?>a*)a/` on `"aa"`, this finds
  one. A possessive repeat of one character is exact. In a pattern with a
  backreference they do not stop the backtracker from trying the other ways
  through their body either, so such a pattern can run until
  `REGEX_BT_MAX_STEPS`: on an RP2040 that holds the task scheduler up for
  seconds.
- A recursive `\g<n>` is followed 8 levels deep, fewer when the copies
  outgrow the program. A search into input nested deeper raises
  `RegexpError` ("subexpression call nested too deep"), except `match?`
  when it found a match.
- `\b` and `\B` are ASCII in a build without picoruby-regexp-ext: `é` is
  not of a word, so `/\bé/` matches in `"aé"`. (`\w`, `\d` and `\s` are
  ASCII in CRuby too.)
- A lookbehind body may have any bounded length, as in `(?<=a|bc)` or
  `(?<=a{1,3})`; CRuby rejects the second. `(?<=a+)` is an error in both.
  Lookaround nests at most 4 deep.
- On mruby/c, `$~` is one global for the whole program, not one per method call.
- `sub` and `gsub` do not expand `` \` `` or `\'`. An unterminated `\k<name`
  in a replacement stays as written; CRuby raises.
- On mruby, `sub` and `gsub` with a String pattern and a String replacement
  search the bytes and make no Regexp. The `MatchData` in `$~` makes the
  Regexp when `regexp` is called. Two things follow:
  - On a frozen `MatchData`, each call of `regexp` makes a new Regexp, so
    two calls do not give the same object (`equal?`).
  - A pattern longer than the engine takes (2,045 bytes of ASCII) still
    substitutes, but `regexp` raises `RegexpError` ("pattern too large").
    `names`, `named_captures` and `[]` with a name do not need the Regexp.
- `Regexp.compile("a")` answers the same frozen Regexp as the literal `/a/`
  (Allocation); in CRuby `compile` is `new`, a fresh unfrozen object.

## Allocation

On mruby, the binding allocates as CRuby does, or less:

- A regexp literal is one frozen `Regexp` per source, options and byte flag
  (the compiler evaluates a literal as `Regexp.compile(source)`, and that
  entry serves a FIFO cache of `PICORB_REGEXP_CACHE_SIZE` entries: 32 on a
  POSIX host, 8 on a device; 0 turns it off). The pattern compiles once; an
  evaluation costs the source String the compiler emits, and the String of
  its flags when it has any. An entry keeps its compiled program and scratch
  block for as long as it stays in the cache: about 300 bytes for `/a/`, 1.1
  KB for `/GET (\S+)/`, 5.6 KB for a 47-byte date pattern with 6 groups, 47
  KB for an alternation of 100 words. A `Regexp` larger than
  `PICORB_REGEXP_CACHE_MAX_BYTES` (16 KB on a POSIX host, 1 KB on a device)
  is answered frozen but not entered, so the cache holds at most the entry
  count times that. A build sets either with `conf.cc.defines`. An
  interpolated literal `/#{x}/` goes the same way, so a stream of distinct
  sources turns the cache over without growing it.
- A match that publishes `$~` (`=~`, `===`, `index`, `[]`, `start_with?`,
  `sub` with a String...) refills the scope's `MatchData` in place until
  Ruby code has seen it: a read of `$~` (also `$1`, `$&` and friends), an
  assignment to it, `Regexp.last_match`, `match`, or a `dup`. A seen
  `MatchData` is left intact and the next match makes a new one. The
  subject copy a `MatchData` keeps is the subject itself when it is frozen,
  or the earlier copy when the text is the same, so a loop matching one
  String allocates nothing; `match?` makes no `MatchData`.
- Rest arguments are read from the VM stack (`mrb_get_args("*!")`):
  `start_with?`, `sub`, `gsub`, and `index`, `rindex`, `[]`, `slice`,
  `slice!` with a String or Integer argument allocate nothing of their own.

## Example

```ruby
md = /(\w+)\s(\w+)/.match("hello world")
md[0]        # => "hello world"
md.captures  # => ["hello", "world"]

/\A\d+\z/.match?("123")        # => true
"abc 42 def" =~ /\d+/          # => 4
/./.match("あい", 1)[0]        # => "い"

case "2024-01-15"
when /\A\d{4}-\d{2}-\d{2}\z/ then :date
when /\A\d+\z/               then :number
else                              :other
end
# => :date
```

## Changing the engine

Edit `lib/regex_engine.c` and `lib/regex_engine.h` in this gem. They are the
master copy of the engine. Another project can carry the two files as they
are, because they depend on the C library only. Keep them free of PicoRuby
names for that reason.

The engine calls `regex_malloc`, `regex_realloc` and `regex_free`. The host
defines them: `src/mruby/regexp.c` and `src/mrubyc/regexp.c` do it here.
