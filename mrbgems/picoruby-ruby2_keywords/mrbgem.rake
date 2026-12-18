MRuby::Gem::Specification.new('picoruby-ruby2_keywords') do |spec|
  spec.license = 'MIT'
  spec.author  = 'HASUMI Hitoshi'
  spec.summary = 'Module#ruby2_keywords and Proc#ruby2_keywords that mark nothing (mruby VM only)'
  spec.description = 'CRuby libraries such as delegate call ruby2_keywords when they load. ' \
                     'These methods let them load; keywords that pass through *args stay a positional Hash.'

  spec.add_dependency 'picoruby-mruby'
end
