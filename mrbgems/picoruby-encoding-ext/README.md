# picoruby-encoding-ext

This gem adds parts of the `Encoding` API on the mruby VM.
CRuby libraries such as IRB use these parts.

```ruby
Reline.encoding_system_needs.name   # => "UTF-8" (irb/input-method.rb)
"a".b.encoding.name                 # => "ASCII-8BIT"

LEGACY_ENCODING_ALIAS_MAP = {
  'ujis' => Encoding::EUC_JP,   # irb/locale.rb
  'euc' => Encoding::EUC_JP
}
```

## Usage

Add the gem to the build config:

```ruby
conf.gem core: "picoruby-encoding-ext"
```

The host build (`build_config/default.rb`) has the gem.

## Behavior

mruby-encoding has UTF-8 and binary strings only.
Its `Encoding` is a module, and its constants are names as frozen strings.
It adds no new encodings.

The gem replaces each constant with an `Encoding::Name` of the same text.
`Encoding::Name` is a subclass of `String`.

- `Encoding::Name#name` returns the name as a plain `String`, as CRuby does.
- mruby-encoding reads the constants each time.
  `String#encoding` and `Encoding.find` return the new values.
- The C side of mruby takes the value as a `String`.
  `force_encoding(Encoding::BINARY)` works as before.
- An alias keeps the value of its encoding.
  `Encoding::BINARY` is the same object as `Encoding::ASCII_8BIT`.
- Other strings do not get `#name`.

The gem also adds `Encoding::EUC_JP`, with the name `"EUC-JP"`.
It is a name only.
mruby cannot keep a string in EUC-JP.
`Encoding.find("EUC-JP")` still raises `ArgumentError`.

These points differ from CRuby:

- `Encoding::UTF_8.class` is `Encoding::Name`, not `Encoding`.
- `Encoding::UTF_8 == "UTF-8"` is `true`.

## Scope

The gem takes the parts of the `Encoding` API that CRuby libraries use and mruby-encoding does not have.
Add a part here when a CRuby library needs it.
