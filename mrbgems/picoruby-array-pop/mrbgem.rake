MRuby::Gem::Specification.new('picoruby-array-pop') do |spec|
  spec.license = 'MIT'
  spec.author  = 'HASUMI Hitoshi'
  spec.summary = 'The count argument of Array#pop (mruby VM only)'
  spec.description = 'Array#pop of mruby takes no argument. ' \
                     'This gem adds the count, as CRuby has it, until mruby does.'

  spec.add_dependency 'picoruby-mruby'
end
