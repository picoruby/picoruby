# picoruby-uri

Simplified, CRuby-compatible `URI` utilities for PicoRuby. Pure Ruby, so it
runs on microcontroller targets and on picoruby.wasm alike.

Extracted from picoruby-net-http (which now depends on this gem).

## API

```ruby
require 'uri'

uri = URI.parse("https://example.com:8443/search?q=ruby#top")
URI("https://example.com/")   # URI.parse of a String; a URI is answered as it is
uri.scheme      # => "https"
uri.host        # => "example.com"
uri.port        # => 8443
uri.path        # => "/search"
uri.query       # => "q=ruby"
uri.fragment    # => "top"
uri.request_uri # => "/search?q=ruby"

ref = URI.parse("/search?q=ruby")   # a relative reference
ref.class       # => URI::Generic
ref.scheme      # => nil
ref.host        # => nil
ref.path        # => "/search"
ref.relative?   # => true

URI.encode_www_form_component("hello world") # => "hello+world"
URI.encode_www_form(page: 2, q: "hello world")
# => "page=2&q=hello+world"

URI.decode_www_form_component("hello+world%21") # => "hello world!"
URI.decode_www_form("page=2&q=hello+world")
# => [["page", "2"], ["q", "hello world"]]
```

- `URI.parse` takes an `http` or `https` URI, or a relative reference.
  Another scheme, or a port that is not a number, raises
  `URI::InvalidURIError`, a subclass of `URI::Error` as in CRuby.
- The classes are the ones of CRuby:
  - `URI::HTTP` for `http`, with `request_uri`.
  - `URI::HTTPS` for `https`, a subclass of `URI::HTTP`.
  - `URI::Generic` for a relative reference. The parts that are not
    there are `nil`, and the path is `""` then.
- `URI::URIClass` is the old name of `URI::HTTP`.
- `Kernel#URI` is CRuby's: `URI.parse` of a String, a `URI::Generic` as it is,
  and `ArgumentError` for anything else. A String only: mruby does no implicit
  conversion (`to_str`), so CRuby's `String.try_convert` has no counterpart here.
- The path of an `http` or `https` URI with no path is `"/"`. CRuby gives
  `""`.
- `encode_www_form_component` follows CRuby: bytes outside `[A-Za-z0-9*-._]`
  are percent-encoded byte-wise (multibyte UTF-8 works), a space becomes
  `+`, and the tilde is encoded (`%7E`).
- `encode_www_form` accepts a Hash or an Array of `[key, value]` pairs. Array
  values are expanded as repeated keys, and a `nil` value is emitted without
  an equals sign, matching CRuby.
- `decode_www_form_component` is the inverse of `encode_www_form_component`:
  `+` is a space and `%XX` a byte. A `%` not followed by two hex digits
  raises `ArgumentError`, as in CRuby. The encoding argument is accepted and
  ignored.
- `decode_www_form` gives an Array of `[key, value]` pairs, as CRuby does: a
  pair with no `=` has `""` as its value, a bad `%` is kept as it is, and
  `separator:` is `"&"` by default. The input must be ASCII.
