MRuby::Gem::Specification.new('picoruby-string-new') do |spec|
  spec.license = 'MIT'
  spec.author  = 'HASUMI Hitoshi'
  spec.summary = 'The encoding: and capacity: keywords of String.new (mruby VM only)'
  spec.description = 'String#initialize of mruby takes one optional argument and no keywords. ' \
                     'This gem adds encoding: and capacity:, as CRuby has them, until mruby does.'

  spec.add_dependency 'picoruby-mruby'
  # String#force_encoding
  spec.add_dependency 'mruby-encoding', gemdir: "#{MRUBY_ROOT}/mrbgems/picoruby-mruby/lib/mruby/mrbgems/mruby-encoding"
end
