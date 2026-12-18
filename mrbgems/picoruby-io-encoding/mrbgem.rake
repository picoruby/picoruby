MRuby::Gem::Specification.new('picoruby-io-encoding') do |spec|
  spec.license = 'MIT'
  spec.author  = 'HASUMI Hitoshi'
  spec.summary = 'IO#external_encoding and IO#internal_encoding (mruby VM only)'
  spec.description = 'mruby-io has no IO#external_encoding. This gem adds it, and IO#internal_encoding, ' \
                     'as StringIO of mruby has them, until mruby-io does.'

  spec.add_dependency 'picoruby-mruby'
  spec.add_dependency 'mruby-io', gemdir: "#{MRUBY_ROOT}/mrbgems/picoruby-mruby/lib/mruby/mrbgems/mruby-io"
end
