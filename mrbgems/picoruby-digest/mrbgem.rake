MRuby::Gem::Specification.new('picoruby-digest') do |spec|
  spec.license = 'MIT'
  spec.author  = 'HASUMI Hitoshi'
  spec.summary = "CRuby's Digest classes over MbedTLS::Digest"
  spec.description = 'Digest::MD5, SHA1, SHA256, SHA384, SHA512 and SHA2 with the API of CRuby, for the mruby VM.'

  # Digest::SHA256.digest and Digest::SHA256#digest have one name, which a
  # class of mruby/c cannot have for both; Digest#digest also needs the
  # dup of MbedTLS::Digest, which is on the mruby VM only
  spec.add_conflict 'picoruby-mrubyc'
  spec.add_dependency 'picoruby-mbedtls'
  spec.add_dependency 'picoruby-base64'

  spec.require_name = 'digest'
  spec.require_features = ['digest/md5', 'digest/sha1', 'digest/sha2']
end
