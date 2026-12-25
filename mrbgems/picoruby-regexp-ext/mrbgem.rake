MRuby::Gem::Specification.new('picoruby-regexp-ext') do |spec|
  spec.license = 'MIT'
  spec.author  = 'HASUMI Hitoshi'
  spec.summary = 'Unicode parts of Regexp for picoruby-regexp: \X and \p{...} (mruby VM only)'

  spec.add_dependency 'picoruby-mruby'
  spec.add_dependency 'picoruby-regexp'

  # regex_engine.h, for regex_set_grapheme_end and regex_set_property
  spec.cc.include_paths << "#{dir}/../picoruby-regexp/lib"
end
