# picoruby-string-new

This gem adds the `encoding:` and `capacity:` keywords to `String.new` on the mruby VM.

`String#initialize` of mruby takes one optional argument and no keywords.
CRuby libraries such as Reline call `String.new` with the keywords:

```ruby
String.new("\e[200~", encoding: Encoding::ASCII_8BIT)   # reline/io/ansi.rb
```

This gem is temporary.
Remove it when `String#initialize` of mruby takes the keywords.

## Usage

Add the gem to the build config:

```ruby
conf.gem core: "picoruby-string-new"
```

The host build (`build_config/default.rb`) has the gem.

## Behavior

- `encoding:` sets the encoding of the new string with `String#force_encoding`.
  An unknown name raises `ArgumentError`.
- `capacity:` takes an Integer and changes nothing.
  In CRuby, it only reserves memory.
  Any other value raises `TypeError`.
- The gem wraps the `String#initialize` of mruby in Ruby.
  Thus each `String.new` costs one more method call.

`String.new` with no source string gives a UTF-8 string, as before.
CRuby gives an ASCII-8BIT string.
This gem does not change that.
