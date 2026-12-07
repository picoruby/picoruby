# picoruby-digest

The `Digest` classes of CRuby, over `MbedTLS::Digest` of picoruby-mbedtls.
The gem is for the mruby VM only.

## Usage

```ruby
require 'digest'          # also 'digest/md5', 'digest/sha1', 'digest/sha2'

Digest::SHA256.hexdigest("Hello, World!")
# => "dffd6021bb2bd5b0af676290809ec3a53191dd81c7f70a4b28688a362182986f"
Digest::MD5.digest("abc")          # 16 bytes
Digest::SHA1.base64digest("abc")

d = Digest::SHA256.new
d << "Hello, "
d.hexdigest       # the hash of "Hello, "; the input goes on
d.update("World!")
d.hexdigest!      # the hash of "Hello, World!"; the input starts over

Digest::SHA2.new(512).hexdigest("abc")
```

## Classes

- `Digest::MD5`
- `Digest::SHA1`
- `Digest::SHA256`
- `Digest::SHA384`
- `Digest::SHA512`
- `Digest::SHA2`: SHA-256, SHA-384 or SHA-512, by the bit length given to `new`.

All of them are subclasses of `Digest::Base`, which is a `Digest::Class`. As in CRuby, a class of its own can be a subclass of `Digest::Class` too: it gives `update`, `reset` and a private `finish` (the hash of the input so far), and `Digest::Instance`, which `Digest::Class` includes, gives the rest.

## Methods

- Class methods: `digest`, `hexdigest`, `base64digest`, `file`.
- Instance methods:
  - `update`, `<<`, `reset`, `file`
  - `digest`, `hexdigest`, `base64digest`, `to_s`
  - `digest!`, `hexdigest!`, `base64digest!`
  - `==`, `inspect`
  - `digest_length`, `length`, `size`, `block_length`
- `Digest.hexencode`.

`digest` without a bang does not change the input. It ends a `clone` of the digest, whose `MbedTLS::Digest` is a `dup` of this one; a `dup` or `clone` of a digest goes on by itself. `digest(str)` gives the hash of `str` alone and leaves no input, as in CRuby.

## Limits

- The gem is not for mruby/c. A class of mruby/c cannot have a class method and an instance method with one name (`digest`). `dup` of `MbedTLS::Digest` is also on the mruby VM only.
- `Digest::SHA2` takes 256, 384 and 512. SHA-224 is not there.
