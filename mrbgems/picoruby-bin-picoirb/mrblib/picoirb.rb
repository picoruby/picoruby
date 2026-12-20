# The gems that CRuby's IRB runs on, found for picoirb and for
# Binding#irb in any program of the host build. PicoIRB::LOCKFILE, the
# Gemfile.lock of this gem, comes from a file that mrbgem.rake writes.
#
# The gems of the lock go on $LOAD_PATH (Gem.setup) from lib/picoruby/gems
# beside the executable's bin/, then from GEM_PATH and GEM_HOME. As in
# CRuby, they come after the directories already there (bin/picoruby puts
# those of -I and RUBYLIB at start), and RUBYLIB's come before them.

module PicoIRB
  class << self
    def gem_path
      path = [] #: Array[String]
      # Only beside a known executable: with no path to it, the prefix of
      # RbConfig is ".", and the gems would come from the working directory
      if RbConfig.ruby
        path << File.join(RbConfig::CONFIG["prefix"], "lib", "picoruby", "gems")
      end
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
      before = $LOAD_PATH.dup
      # Gem.skipped_specs keeps the names of every earlier Gem.setup: only
      # the ones this call adds are of this lock
      skipped = Gem.skipped_specs.size
      Gem.setup(lock, path, strict: false)
      # Gem.setup puts the gems first: move them behind the directories
      # that were there
      $LOAD_PATH.replace(before + ($LOAD_PATH - before))
      missing = Gem.skipped_specs[skipped, Gem.skipped_specs.size - skipped] || []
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
      # picoirb does not read RUBYLIB at start; bin/picoruby has put its
      # directories there already, after those of -I
      rubylib = ENV["RUBYLIB"]
      if rubylib
        dirs = rubylib.split(":")
        i = dirs.size - 1
        while 0 <= i
          dir = dirs[i]
          $LOAD_PATH.unshift(dir) unless dir.empty? || $LOAD_PATH.include?(dir)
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
  def irb(show_code: true)
    PicoIRB.setup
    require "irb"
    irb(show_code: show_code)
  end
end
