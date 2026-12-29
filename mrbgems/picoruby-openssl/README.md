# picoruby-openssl

The parts of CRuby's `openssl` that Mbed TLS gives: digests, HMAC, PBKDF2,
the AES ciphers, random bytes and the constant-time comparisons, with the
API of CRuby, over picoruby-mbedtls and picoruby-digest. For the mruby VM.

```ruby
require 'openssl'

OpenSSL::Digest::SHA256.hexdigest("abc")
OpenSSL::Digest.new("sha1").update("abc").digest
OpenSSL::HMAC.hexdigest("SHA256", "key", "data")
OpenSSL::PKCS5.pbkdf2_hmac("password", "salt", 1000, 32, "SHA256")

cipher = OpenSSL::Cipher.new("aes-256-gcm").encrypt
key = cipher.random_key
iv = cipher.random_iv
cipher.auth_data = "header"
ciphertext = cipher.update("a message") + cipher.final
tag = cipher.auth_tag

cipher = OpenSSL::Cipher.new("aes-256-gcm").decrypt
cipher.key = key
cipher.iv = iv
cipher.auth_tag = tag
cipher.auth_data = "header"
cipher.update(ciphertext) + cipher.final # => "a message"

OpenSSL.fixed_length_secure_compare(tag, tag)
OpenSSL::Random.random_bytes(16)
```

## API

- `OpenSSL::Digest`: `new(name, data = nil)` with `"MD5"`, `"SHA1"`,
  `"SHA256"`, `"SHA384"` or `"SHA512"` in either case (`"sha-256"` too),
  or another `OpenSSL::Digest`; the subclasses `MD5`, `SHA1`, `SHA256`,
  `SHA384` and `SHA512`; `digest`, `hexdigest` and `base64digest` as class
  methods (`Digest.digest(name, data)`, `SHA256.digest(data)`) and as
  instance methods, `update` (`<<`), `reset`, `name`, `digest_length`,
  `block_length`, `==`, and the rest of picoruby-digest's
  `Digest::Instance`. A `dup` goes on apart from the original.
- `OpenSSL::HMAC`: `new(key, digest)`, `update` (`<<`), `reset`, `digest`,
  `hexdigest` (`to_s`, `inspect`), `base64digest`, `==`, and the class
  methods `digest`, `hexdigest` and `base64digest` `(digest, key, data)`.
  Every algorithm of `OpenSSL::Digest`.
- `OpenSSL::PKCS5.pbkdf2_hmac(pass, salt, iterations, length, digest)`,
  `pbkdf2_hmac_sha1`, and `OpenSSL::KDF.pbkdf2_hmac(pass, salt:,
  iterations:, length:, hash:)`.
- `OpenSSL::Cipher`: the ciphers of `MbedTLS::Cipher`, `aes-128-cbc`,
  `aes-192-cbc`, `aes-256-cbc`, `aes-128-gcm`, `aes-192-gcm` and
  `aes-256-gcm` (`Cipher.ciphers`); `encrypt`, `decrypt`, `key=`, `iv=`,
  `random_key`, `random_iv`, `update` (`<<`), `final`, `reset`, `name`,
  `key_len`, `iv_len`, `block_size`, `authenticated?`, and for GCM
  `auth_data=`, `auth_tag=` and `auth_tag(len = 16)`. The IV is zeros until
  set. CBC pads with PKCS#7.
- `OpenSSL.fixed_length_secure_compare`, `OpenSSL.secure_compare`,
  `OpenSSL::Random.random_bytes`.
- The errors: `OpenSSL::OpenSSLError`, `Digest::DigestError`,
  `Cipher::CipherError`, `Cipher::AuthTagError`, `KDF::KDFError`.

## Differences from CRuby

- `Cipher#update` collects the input and answers `""`; `final` answers the
  whole output. Mbed TLS wants the key, the IV and the additional data
  before any input, and the callers of OpenSSL set the tag and the
  additional data in either order. The output of `update` plus `final` is
  the same.
- `Cipher#padding = 0` raises `CipherError`: Mbed TLS pads CBC here, and
  there is no way to turn it off. `Cipher#iv_len=` is not there.
- A GCM tag of 1 to 3 bytes fails the check, also when it is right. Mbed
  TLS checks a tag of 4 to 16 bytes only. OpenSSL checks 1 to 16 bytes.
- The deprecated cipher classes (`OpenSSL::Cipher::AES`, `AES256`, ...)
  are not there; name the cipher.
- The error messages name the cause in a few words, without OpenSSL's
  library context.
- `OpenSSL::SSL` is in picoruby-openssl-ssl. X.509, PKey, BN and the rest of
  `openssl` are not here. picoruby-mbedtls has its own `MbedTLS::PKey`.
- HMAC and PBKDF2 are in Ruby over the digests, so PBKDF2 with many
  iterations is slow next to C.
