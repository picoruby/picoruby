MRuby::Gem::Specification.new('picoruby-openssl') do |spec|
  spec.license = 'MIT'
  spec.author  = 'Akira Matsuda'
  spec.summary = "CRuby's openssl, the parts over Mbed TLS (mruby VM only)"
  spec.description = 'OpenSSL::Digest, HMAC, PKCS5, KDF, Cipher (AES-CBC and AES-GCM), Random and the secure comparisons with the API of CRuby, over picoruby-mbedtls and picoruby-digest.'

  spec.add_dependency 'picoruby-mbedtls'
  spec.add_dependency 'picoruby-digest'
  spec.add_dependency 'picoruby-random'
  spec.add_dependency 'picoruby-base64'

  spec.require_name = 'openssl'
end
