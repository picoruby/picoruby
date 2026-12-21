MRuby::Gem::Specification.new('picoruby-aot-external') do |spec|
  spec.license = 'MIT'
  spec.author  = 'HASUMI Hitoshi'
  spec.summary = 'A gem picoruby-aot compiles from a gemdir: outside the scanned gems (tests only)'

  spec.add_dependency 'picoruby-mruby'
  spec.aot = true
end
