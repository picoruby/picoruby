MRuby::Gem::Specification.new('picoruby-string-grapheme') do |spec|
  spec.license = 'MIT'
  spec.author  = 'HASUMI Hitoshi'
  spec.summary = 'String#grapheme_clusters and String#each_grapheme_cluster (mruby VM only)'
  spec.description = 'Splits a string into extended grapheme clusters (UAX #29) with the ' \
                     'tables and rules of picoruby-regexp-ext, the ones \X of Regexp uses.'

  spec.add_dependency 'picoruby-mruby'
  spec.add_dependency 'picoruby-regexp-ext'

  # grapheme.h, for grapheme_end
  spec.cc.include_paths << "#{dir}/../picoruby-regexp-ext/src"
end
