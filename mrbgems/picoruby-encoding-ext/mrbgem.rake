MRuby::Gem::Specification.new('picoruby-encoding-ext') do |spec|
  spec.license = 'MIT'
  spec.author  = 'HASUMI Hitoshi'
  spec.summary = 'Parts of the Encoding API that CRuby libraries use (mruby VM only)'
  spec.description = 'mruby-encoding has UTF-8 and binary strings only. This gem adds the parts of ' \
                     'the Encoding API that CRuby libraries such as IRB name, without new encodings.'

  spec.add_dependency 'picoruby-mruby'
  spec.add_dependency 'mruby-encoding', gemdir: "#{MRUBY_ROOT}/mrbgems/picoruby-mruby/lib/mruby/mrbgems/mruby-encoding"
end
