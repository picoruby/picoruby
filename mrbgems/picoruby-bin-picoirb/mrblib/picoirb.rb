# The gems that CRuby's IRB runs on, found for picoirb and for
# Binding#irb in any program of the host build. PicoIRB::LOCKFILE, the
# Gemfile.lock of this gem, comes from a file that mrbgem.rake writes.
#
# The gems of the lock go on $LOAD_PATH (Gem.setup) from lib/picoruby/gems
# beside the executable's bin/, then from GEM_PATH and GEM_HOME. RUBYLIB's
# directories come before them, as in CRuby.

module PicoIRB
  class << self
    def gem_path
      own = File.join(RbConfig::CONFIG["prefix"], "lib", "picoruby", "gems")
      path = [own]
      others = Gem.path
      i = 0
      n = others.size
      while i < n
        path << others[i] unless path.include?(others[i])
        i += 1
      end
      path
    end

    # Puts the gems of the lock on $LOAD_PATH. Raises LoadError, with one
    # line for each part of the message, when they cannot be loaded.
    def setup
      return if @setup_done
      lock = Gem::Lockfile.parse(LOCKFILE)
      path = gem_path
      Gem.setup(lock, path, strict: false)
      missing = Gem.skipped_specs
      unless missing.empty?
        raise LoadError, [
          "these gems are not installed: #{missing.join(", ")}",
          "looked in: #{path.join(":")}",
          "run `rake picoirb:gems` in the PicoRuby repository, or set GEM_PATH"
        ].join("\n")
      end
      prism = lock.specs["prism"]
      if prism && prism.version != Prism::VERSION
        raise LoadError, [
          "the lock has prism #{prism.version}, but this PicoRuby compiles Prism #{Prism::VERSION}",
          "the Ruby files of prism must be of the same version as its C sources"
        ].join("\n")
      end
      rubylib = ENV["RUBYLIB"]
      if rubylib
        dirs = rubylib.split(":")
        i = dirs.size - 1
        while 0 <= i
          $LOAD_PATH.unshift(dirs[i]) unless dirs[i].empty?
          i -= 1
        end
      end
      @setup_done = true
    end
  end
end

class Binding
  # Before IRB is loaded: load it, as the prelude of CRuby does, and call
  # the Binding#irb that IRB defines in place of this one.
  def irb
    PicoIRB.setup
    require "irb"
    irb
  end
end
