# picoruby-json

JSON parser and generator library for PicoRuby.

## Usage

```ruby
require 'json'

# Parse JSON string
data = JSON.parse('{"name":"PicoRuby","version":1}')
puts data["name"]  # => "PicoRuby"

# Generate JSON string
json = JSON.generate({name: "PicoRuby", values: [1, 2, 3]})
puts json  # => '{"name":"PicoRuby","values":[1,2,3]}'

# Dig into nested JSON without full parsing
digger = JSON::Digger.new('{"user":{"name":"Alice"}}')
result = digger.dig("user", "name").parse
puts result  # => "Alice"
```

## API

### Module Methods

- `JSON.parse(string, symbolize_names: false, max_nesting: 100, allow_nan: false, allow_trailing_comma: false, freeze: false, on_load: nil)` - Parse JSON string and return Ruby object.
  Arrays and Hashes nested deeper than `max_nesting` raise `JSON::NestingError`; `false` sets no limit,
  and `JSON.load` and `JSON.parse!` have none by default. `allow_nan: true` reads `NaN`, `Infinity` and
  `-Infinity`, as `JSON.load` and `JSON.parse!` do by default. `allow_trailing_comma: true` takes one
  comma after the last element of an Array or a Hash. `freeze: true` freezes the value and all that is
  in it; on FemtoRuby, which cannot freeze an object, it has no effect. `on_load` is called with each
  value, the inner ones and the keys first, and what it returns takes the place of the value
- `JSON.load(source, proc = nil)` - Parse a String or what `read` of an IO returns; `nil` for an empty one.
  `proc` is the `on_load` of `JSON.parse`
- `JSON.generate(object)` - Generate JSON string from Ruby object. A String that is not valid UTF-8
  raises `JSON::GeneratorError`. With `strict: true` an object that JSON has no value for raises it too,
  instead of being written with its `to_json`, and so does a key that is no String or Symbol
- `JSON.dump(object, io = nil, limit = nil)` - `JSON.generate` that also writes `NaN` and `Infinity`, to `io`
  when given. Arrays and Hashes nested deeper than `limit` raise `JSON::NestingError`; it is 100 by default,
  and 0 sets none. `JSON.dump(object, limit)` and options such as `ascii_only: true` work too
- `JSON(object)` - Parse a String, generate from anything else

### JSON::Coder

```ruby
coder = JSON::Coder.new(symbolize_names: true) { |object, is_key| object.to_s }
coder.dump({1 => 2..3})    # => '{"1":"2..3"}'
coder.load('{"a":[1]}')    # => {a: [1]}
```

- `JSON::Coder.new(options) { |object, is_key| ... }` - Keep the options of `JSON.parse` and
  `JSON.generate` in one object. It generates with `strict: true`, and what JSON has no value for is
  written as what the block returns. The block also gets an object of a subclass of Hash, Array or
  String, a key that is no String or Symbol (with `is_key` true), and `NaN` and `Infinity` without
  `allow_nan: true`
- `dump(object, io = nil)`, `load(string)`, `load_file(path)` - `generate` and `parse` are other names of
  the first two

`JSON::VERSION` is the version of the json gem that `JSON::Coder` follows.

### JSON::Digger

- `JSON::Digger.new(json_string)` - Create digger for efficient partial parsing. It has no
  `allow_nan`: a value with the `NaN` or `Infinity` that `JSON.dump` may write cannot be parsed.
  The rest of the JSON is not fully checked
- `dig(*keys)` - Navigate to specific path in JSON
- `parse()` - Parse the value at current path

## Supported Types

- **JSON → Ruby**: Object → Hash, Array → Array, String → String, Number → Integer/Float, true/false → TrueClass/FalseClass, null → nil
- **Ruby → JSON**: Hash, Array, String, Integer, Float, TrueClass, FalseClass, NilClass

## Notes

- Use `JSON::Digger` for efficiently extracting specific values from large JSON without parsing everything
