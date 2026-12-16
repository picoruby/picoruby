MRuby::Gem::Specification.new('picoruby-rubygems') do |spec|
  spec.license = 'MIT'
  spec.author  = 'Akira Matsuda'
  spec.summary = "RubyGems as CRuby libraries touch it, and a Gemfile.lock's gems on the load path (mruby VM only)"
  spec.description = "Gem::Version, Gem::Requirement, Gem::Specification and the rest of Gem that libraries read while loading; Gem::Lockfile, a parser for Gemfile.lock; and Gem.setup, which puts the lock's gems on $LOAD_PATH from a RubyGems directory (GEM_PATH), as bundler/setup does for pure-Ruby gems."

  spec.require_name = 'rubygems'
  spec.add_dependency 'picoruby-mruby'
  # LoadError, which Gem::LoadError descends from, is picoruby-require's
  spec.add_dependency 'picoruby-require'
  spec.add_dependency 'picoruby-regexp'
  spec.add_dependency 'picoruby-env'
end
