# picoruby-rubygems

RubyGems as CRuby libraries touch it while they load, and a `Gemfile.lock`'s gems on the load path from a RubyGems directory. mruby VM only; part of the host build (`build_config/default.rb`).

Pure-Ruby gems written for CRuby run on PicoRuby's host build when their files are on `$LOAD_PATH` and the `Gem` they read at load time exists. This gem supplies both halves without CRuby: `Gem::Version`, `Gem::Requirement`, `Gem::Specification` and the rest of `Gem` that libraries call, and `Gem.setup`, which reads a `Gemfile.lock`, finds each gem under `GEM_PATH` and prepends its require paths to `$LOAD_PATH`, as `bundler/setup` does. Nothing here installs or resolves gems, and `require` is not hooked.

## Installation

```ruby
conf.gem core: "picoruby-rubygems"
```

It is in `default.rb`. It needs picoruby-require (for `LoadError`), picoruby-regexp and picoruby-env; picoruby-rbconfig, when present, gives `Gem.ruby` the running interpreter's path.

## Usage

```ruby
require "rubygems"

# The gems of the nearest Gemfile.lock, from the directories GEM_PATH and
# GEM_HOME name (RubyGems' layout: gems/<name>-<version>, specifications/)
Gem.setup

# A lock and directories named explicitly; a gem missing from every
# directory is skipped and listed, instead of raising
Gem.setup("/path/to/Gemfile.lock", ["/opt/gems"], strict: false)
Gem.skipped_specs   #=> ["sqlite3-2.9.0-arm64-darwin"]

require "rake"      # now the rake gem's file
Gem.loaded_specs["rake"].version  #=> #<Gem::Version "13.3.1">
gem "rake", "~> 13.0"             # true, or Gem::MissingSpecError
```

```sh
GEM_PATH=$(ruby -e 'print Gem.default_dir') picoruby -e 'require "rubygems"; Gem.setup; require "optparse"'
```

A lock that lists one of the Ruby's default gems (`optparse`, `fileutils`, ...) gets the Ruby's `rubylibdir` on the load path, after the installed gems, as CRuby has it.

`Gem.find_lockfile` takes `BUNDLE_GEMFILE` (`.lock` appended) when it is set, else the `Gemfile.lock` or `gems.locked` of the working directory or a directory above it.

## API

- `Gem::Version`: `new`, `correct?`, `create`, `version`/`to_s`, `segments`, `prerelease?`, `release`, `bump`, `canonical_segments`, `approximate_recommendation`, `<=>` and `Comparable`, `eql?`, `hash`. CRuby's grammar and ordering: versions compare by their canonical segments (`1.0.0.a` equals `1.a`), a letter segment (a prerelease tag) sorts before a number, `-` reads as `.pre.`.
- `Gem::Requirement`: `new(*reqs)`, `parse`, `create`, `default`, `satisfied_by?` (`===`, `=~`), `none?`, `requirements`, `to_s`; the operators `=`, `!=`, `>`, `<`, `>=`, `<=`, `~>`.
- `Gem::Dependency`: `name`, `requirement`, `type`, `match?`.
- `Gem::Specification`: `name`, `version`, `platform`, `dependencies`, `gem_dir` (`full_gem_path`), `require_paths`, `full_require_paths`, `source`, `loaded_from`, `default_gem?`, `full_name`, `add_dependency`; `Specification.find_by_name(name, *reqs)` (`Gem::MissingSpecError`, `Gem::MissingSpecVersionError`), `find_all_by_name`, `to_a`, `latest_specs(prerelease = false)` (the loaded specs, not the installed ones), `each`, `reset`.
- `Gem::Platform`: `RUBY`, `Platform.local`, `new(arch)` (a String, an Array or a Platform), `cpu`, `os`, `version`, `to_a`, `to_s`, `==`, `===`; CRuby's parsing (`arm64-darwin24` is `["arm64", "darwin", "24"]`, written `arm64-darwin-24`) and matching.
- `Gem::PathSupport`: `home`, `path`.
- `Gem::Lockfile`: `parse(text, path = nil)`, `load(path)`; `sources` (`type` `:gem`/`:path`/`:git`, `remote`, `revision`, `branch`, `specs`), `specs` (by name: `version`, `platform`, `dependencies`, `source`, `full_name`), `spec_names` (lock order), `dependencies`, `pinned`, `platforms`, `bundled_with`, `ruby_version`, `sections`.
- `Gem.setup(lockfile = Gem.find_lockfile, gem_path = Gem.path, strict: true)`, `Gem.find_lockfile(dir = Dir.pwd)`, `Gem.skipped_specs`, `Gem.loaded_specs`, `Gem.try_activate(path)` (always `false`: `Gem.setup` leaves no gem to activate), `Gem.paths` (a `PathSupport`), `Gem.paths = env`, `Gem.path`, `Gem.dir`, `Gem.clear_paths`, `Gem.ruby`, `Gem.ruby_version`, `Gem.win_platform?`, `Gem.platforms`.
- `Gem::Deprecate`: `deprecate(name, repl, year, month)`, `skip_during`, `skip`, `skip=`. RubyGems' own `rubygems_deprecate` and `rubygems_deprecate_command` are not there.
- `Kernel#gem(name, *requirements)`, private as in CRuby.
- Errors: `Gem::Exception`, `Gem::GemNotFoundException`, `Gem::LoadError` (`name`, `requirement`), `Gem::MissingSpecError`, `Gem::MissingSpecVersionError`, `Gem::ConflictError`.

## How a gem is found

The directories are `Gem.path`: `GEM_PATH`'s entries, then `GEM_HOME` (`Gem.dir`, which is `GEM_HOME`, else the first `GEM_PATH` entry, since PicoRuby has no gem directory of its own), then the `ruby/<version>` directories of Bundler's path. Bundler's path is the app's `.bundle/config` `BUNDLE_PATH` (or `BUNDLE_APP_CONFIG`'s), else the environment's `BUNDLE_PATH`, else the user's `~/.bundle/config` (or `BUNDLE_USER_CONFIG`), in Bundler's order; a relative one is the app's, the directory of `BUNDLE_GEMFILE` or of the lock `Gem.find_lockfile` finds.

- A rubygems.org source: `<gem_path>/gems/<name>-<version>[-<platform>]`, in the first `gem_path` entry that has it. A default gem (its gemspec in `<gem_path>/specifications/default/`) is the Ruby's `rubylibdir` instead, `lib/ruby/<version>` beside `lib/ruby/gems/<version>`, put after the installed gems. A gem the lock lists for several platforms is tried in this order: the line for this platform (`RUBY_PLATFORM` begins with it), the `ruby` line, then the rest; the first whose directory exists is the one loaded (`Lockfile#variants(name)` lists them). A gem that only a line not in use depends on (`mini_portile2`, which `nokogiri`'s `ruby` line needs) may be missing: it is listed in `Gem.skipped_specs`. Require paths come from `<gem_path>/specifications/<full name>.gemspec`, the `require_paths = [...]` line RubyGems writes (concurrent-ruby's is `lib/concurrent-ruby`), else `["lib"]`.
- A path source: the `remote:` resolved against the lock's directory; the gem is `remote/<name>` when `remote/<name>/<name>.gemspec` exists (a repository of several gems, as Rails is), else `remote` when `remote/<name>.gemspec` exists. Require paths from that gemspec's literal `require_paths` or `require_path`, else `["lib"]`.
- A git source: `<gem_path>/bundler/gems/<repository>-<revision's first 12>`, then as a path source.

## What it does not do

Install, fetch or resolve gems; read a `Gemfile` (Bundler's `require` by groups stays with the program); activate an installed gem that is not in a lock; load a C extension (its directory still goes on the load path, and its `require` fails as before); Windows paths. `-I` and `RUBYLIB` are `bin/picoruby`'s.
