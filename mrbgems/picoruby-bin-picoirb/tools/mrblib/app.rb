# picoirb: IRB of CRuby on PicoRuby. picoirb.c defines ARGV, $0,
# PicoIRB::EXECUTABLE (the real path of the executable) and
# PicoIRB::LOCKFILE (the Gemfile.lock of this gem) before this runs.
#
# The gems of the lock go on $LOAD_PATH (Gem.setup) from lib/picoruby/gems
# beside the executable's bin/, then from GEM_PATH and GEM_HOME. RUBYLIB's
# directories come before them, as in CRuby.

module PicoIRB
  class << self
    def gem_path
      own = File.join(File.dirname(File.dirname(EXECUTABLE)), "lib", "picoruby", "gems")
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

    def abort_with(lines)
      i = 0
      n = lines.size
      while i < n
        $stderr.puts "picoirb: #{lines[i]}"
        i += 1
      end
      exit 1
    end

    def setup
      lock = Gem::Lockfile.parse(LOCKFILE)
      path = gem_path
      Gem.setup(lock, path, strict: false)
      missing = Gem.skipped_specs
      unless missing.empty?
        abort_with([
          "these gems are not installed: #{missing.join(", ")}",
          "looked in: #{path.join(":")}",
          "run `rake picoirb:gems` in the PicoRuby repository, or set GEM_PATH"
        ])
      end
      prism = lock.specs["prism"]
      if prism && prism.version != Prism::VERSION
        abort_with([
          "the lock has prism #{prism.version}, but this PicoRuby compiles Prism #{Prism::VERSION}",
          "the Ruby files of prism must be of the same version as its C sources"
        ])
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
    end
  end
end

PicoIRB.setup
require "irb"
# the path CRuby's exe/irb gives: IRB shows its banner for it, and sets
# $0 to "irb". IRB comes from the gem: there is no RBS of it here.
IRB.start(File.join(Gem.loaded_specs["irb"].gem_dir, "exe", "irb")) # steep:ignore
