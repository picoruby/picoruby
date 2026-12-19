# picoruby-io-encoding

This gem adds `IO#external_encoding`, `IO#internal_encoding` and `IO#set_encoding` on the mruby VM.

mruby-io does not have the methods.
CRuby libraries such as Reline and IRB call them:

```ruby
@input.external_encoding || Encoding.default_external   # reline/io/ansi.rb
io.set_encoding(extern, intern)                         # irb/init.rb
```

This gem is temporary.
Remove it when mruby-io has the methods.

## Usage

Add the gem to the build config:

```ruby
conf.gem core: "picoruby-io-encoding"
```

The host build (`build_config/default.rb`) has the gem.

## Behavior

mruby-io reads UTF-8 and binary only.
The methods report the encoding the way `StringIO` of mruby does.

- `IO#external_encoding` returns `Encoding::BINARY` for a binary stream (`IO#binmode?`).
  It returns `Encoding::UTF_8` for any other stream.
  It returns `nil` when the build has no `Encoding` (mruby-encoding).
- `IO#internal_encoding` returns `nil`.

CRuby returns `nil` from `external_encoding` of a write-only stream with no encoding named, such as `$stdout`.
This gem returns `Encoding::UTF_8` there.

`IO#set_encoding(ext, int = nil)` sets the encoding as far as mruby-io can.
It returns the stream.

- `ASCII-8BIT` (`BINARY`) puts the stream in binary mode.
- `UTF-8` and `US-ASCII` change nothing on a text stream.
  `external_encoding` still returns `Encoding::UTF_8`.
- `nil` names `Encoding.default_external`.
- The method takes the form `"ext:int"` in one string.
- The method ignores `int`, because mruby converts nothing on read.
- A name that mruby does not read gives a warning, and the method ignores it.
  CRuby does the same for a name it does not know.

mruby-io cannot take a stream out of binary mode.
On a binary stream, an encoding other than `ASCII-8BIT` raises `IOError`.
CRuby changes the encoding there.
