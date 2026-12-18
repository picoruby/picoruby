# picoruby-io-encoding

This gem adds `IO#external_encoding` and `IO#internal_encoding` on the mruby VM.

mruby-io does not have the methods.
CRuby libraries such as Reline call them:

```ruby
@input.external_encoding || Encoding.default_external   # reline/io/ansi.rb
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
