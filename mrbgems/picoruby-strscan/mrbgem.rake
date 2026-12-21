MRuby::Gem::Specification.new('picoruby-strscan') do |spec|
  spec.license = 'MIT'
  spec.author  = 'Akira Matsuda'
  spec.summary = 'StringScanner, as CRuby\'s strscan'

  spec.require_name = 'strscan'
  spec.add_dependency 'picoruby-regexp'
end
