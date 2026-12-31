# picoruby-yaml

Simple YAML parser and generator library for PicoRuby.

## Usage

```ruby
require 'yaml'

# Parse YAML string
yaml_str = <<~YAML
  name: PicoRuby
  version: 3
  features:
    - small
    - fast
YAML

data = YAML.load(yaml_str)
puts data["name"]  # => "PicoRuby"

# Load YAML from file
config = YAML.load_file("config.yml")

# Generate YAML string
yaml = YAML.dump({name: "PicoRuby", version: 3})
puts yaml
```

## API

The loading and dumping methods of CRuby's `YAML` (Psych), with their
keywords and errors:

- `YAML.load(yaml, permitted_classes: [Symbol], permitted_symbols: [], aliases: false, filename: nil, fallback: nil, symbolize_names: false, freeze: false)`
- `YAML.safe_load(yaml, permitted_classes: [], ...)`: the same keywords, a
  Symbol only if `permitted_classes` has it
- `YAML.unsafe_load(yaml, filename: nil, fallback: false, symbolize_names: false, freeze: false)`
- `YAML.load_file`, `YAML.safe_load_file` and `YAML.unsafe_load_file`, which
  take a file name and the keywords above
- `YAML.dump(obj, io = nil, options = {})` and `YAML.safe_dump(obj, io = nil, options = {})`.
  `safe_dump` takes `permitted_classes`, `permitted_symbols`, `aliases` and
  `stringify_names` options. Other options are taken and not used.
- `obj.to_yaml(options = {})`, the same as `YAML.dump(obj)`
- `YAML.load_tags`, `YAML.dump_tags`, `YAML.add_tag` and `yaml_tag` of a class
- `YAML.domain_types`, `YAML.add_domain_type`, `YAML.add_builtin_type` and `YAML.remove_type`
- The errors `YAML::Exception`, `YAML::SyntaxError`, `YAML::BadAlias`,
  `YAML::AliasesNotEnabled`, `YAML::AnchorNotDefined` and `YAML::DisallowedClass`

As in CRuby:

- An empty document loads as `fallback`, which is `nil`, or `false` for
  `unsafe_load`.
- `load` and `safe_load` raise `YAML::AliasesNotEnabled` for an alias
  (`*name`, `<<: *name`) unless given `aliases: true`.
- `yaml` may be a String or anything that responds to `read`.

`YAML` is not called `Psych` here. Code written for CRuby that names
`Psych` can set `Psych = YAML`.

## Supported Types

- Hashes, Arrays, Strings, Integers, Floats, Booleans, nil
- Comments (lines starting with `#`)
- Nested structures with indentation
- A list at the column of its key, or deeper
- A value on the line of its key, or on the line below
- `---`, `...` and directives; the first document is loaded
- A scalar or a flow collection as the whole document
- Anchors (`&name`), aliases (`*name`) and `<<` merge keys (loading only)
- A key that is the text `<<`, quoted or as `!!str <<`, which merges nothing
- Plain and quoted scalars and flow collections of several lines (loading only)
- Block scalars, `|` and `>`, with `-`, `+` and an indentation of `1` to `9`
  (loading only)
- `!binary` and `!!binary` values, in Base64, and `!!str`, `!!int`, `!!float`,
  `!!bool` and `!!null` ones (loading only)
- Symbols, as `:name`, or as `!ruby/symbol "a b"` when that would not load as
  the Symbol. A Symbol that is a Hash key is dumped as its name

## Notes

- This is a simple implementation, not complete YAML 1.2 spec
- Designed to be small and simple, not fast or feature-complete
- Does not support all YAML features
- Any other tag is ignored: the value loads as it does without it, so an
  object that CRuby dumped as `!ruby/object:Foo` loads as a Hash
- The tables of tags and of domain types are not used to read a document:
  they are there for code that registers its classes and types in them. The
  block of a domain type is not called
- A Hash key loads as a String, without its tag
- A key or a dash with no value loads as `nil`
- A `[` or `{` that nothing closes raises `YAML::SyntaxError`. Other malformed
  documents may load as something else instead
- `strict_integer:` is not taken: an integer is plain digits, with a sign or
  not, so `1_000` is a String
- A Float has a point, and a sign in its exponent: `1.0e+3`, `.5`, `.inf`,
  `.nan`. `1e3` is a String, as it is for Psych
- `freeze: true` leaves the document as it is on mruby/c, which has no
  frozen objects
