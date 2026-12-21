# picoruby-prism

This gem gives the Ruby API of Prism on the mruby VM.
The API includes `Prism.parse`, `Prism.lex` and `Prism.parse_lex`.

```ruby
Prism.parse("1 + 2").value   # => #<Prism::ProgramNode ...>
Prism.lex("a = 1").value.map { |token, _| token.type }
# => [:IDENTIFIER, :EQUAL, :INTEGER, :EOF]
Prism.parse_success?("1 +")  # => false
```

IRB calls these methods to find the end of an input and to color it.

## Usage

Add the define and the gem to the build config of an mruby VM build:

```ruby
conf.cc.defines << "MRC_PRISM_SERIALIZATION"
conf.gem core: "picoruby-prism"
```

The host build (`build_config/default.rb`) has both lines.

Put the lib directory of the prism gem on the load path.
The version of the prism gem must be the same as `Prism::VERSION`:

```sh
picoruby -I <gems>/prism-2.1.0/lib script.rb
```

## How it works

The gem does not have a parser of its own.
It uses the Prism C library that mruby-compiler builds for the compiler.

- The C part (`Prism::LibRubyParser`) calls the serialization API of Prism.
  Each call returns the result as a binary string.
- `mrblib/prism.rb` is a port of `lib/prism.rb` and `lib/prism/ffi.rb` of the prism gem.
  It packs the options and reads the binary string with `Prism::Serialize`.
- The other Ruby files (`node.rb`, `serialize.rb` and more) come from the load path.
  The gem loads them when a program uses Prism for the first time.

CRuby uses the same design when it runs Prism through FFI.

## Build define

mruby-compiler usually leaves out the serialization API of Prism.
`MRC_PRISM_SERIALIZATION` keeps the serialization API in.
The define still leaves out the JSON and the pretty print parts.
Without the define, the C part of this gem does not link.

The gem also adds the define to the build.
mruby-compiler reads the define when its own `mrbgem.rake` runs.
So the define of the gem reaches mruby-compiler only when the build config names this gem first.
The test configs of `rake test:gems` do this.
Any other build config must have the define line.

## Limits

- `Prism.parse_stream` is not available.
- The test binary has no prism gem on the load path.
  The tests cover only `Prism::LibRubyParser`.
- The Ruby files of the prism gem need `StringIO`.
  The host build has mruby-stringio for this.
