MRuby::Gem::Specification.new('picoruby-regexp-ext') do |spec|
  spec.license = 'MIT'
  spec.author  = 'HASUMI Hitoshi'
  spec.summary = 'Unicode parts of Regexp for picoruby-regexp: \X, \p{...} and \b (mruby VM only)'

  spec.add_dependency 'picoruby-mruby'
  spec.add_dependency 'picoruby-regexp'

  # regex_engine.h, for the regex_set_* functions
  spec.cc.include_paths << "#{dir}/../picoruby-regexp/lib"
end
