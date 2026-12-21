MRuby::Gem::Specification.new('picoruby-pathname') do |spec|
  # Ported from CRuby's pathname, whose license this keeps
  spec.license = 'BSD-2-Clause'
  spec.author  = 'Akira Matsuda'
  spec.summary = 'Pathname, as CRuby\'s pathname (mruby VM only)'

  spec.require_name = 'pathname'
  spec.add_dependency 'picoruby-mruby'
end
