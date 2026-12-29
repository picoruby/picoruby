MRuby::Gem::Specification.new('picoruby-ruby2_keywords') do |spec|
  spec.license = 'MIT'
  spec.author  = 'HASUMI Hitoshi'
  spec.summary = 'Module#ruby2_keywords and Proc#ruby2_keywords that mark nothing (mruby VM only)'
  spec.description = 'CRuby libraries such as delegate call ruby2_keywords when they load. ' \
                     'These methods let them load; keywords that pass through *args stay a positional Hash.'

  spec.add_dependency 'picoruby-mruby'
  # Module#private_method_defined? (method_defined? is in the core)
  spec.add_dependency 'mruby-metaprog', gemdir: "#{MRUBY_ROOT}/mrbgems/picoruby-mruby/lib/mruby/mrbgems/mruby-metaprog"
end
