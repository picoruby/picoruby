# RubyGems as CRuby libraries touch it while they load: the Gem module,
# its error classes, the paths of a RubyGems installation (GEM_PATH), and
# the specs of the gems a Gemfile.lock put on the load path (setup.rb).
# Nothing here installs, resolves or hooks require.
module Gem
  VERSION = "0.1.0"

  class Exception < RuntimeError; end
  class GemNotFoundException < Exception; end

  class LoadError < ::LoadError
    attr_accessor :name, :requirement
  end
  class MissingSpecError < LoadError; end
  class MissingSpecVersionError < MissingSpecError; end
  class ConflictError < LoadError; end

  # A platform as CRuby's Gem::Platform reads one: [cpu, os, version],
  # "arm64-darwin24" being ["arm64", "darwin", "24"], written back as
  # "arm64-darwin-24"
  class Platform
    RUBY = "ruby"

    attr_accessor :cpu, :os, :version

    # This platform; RUBY_PLATFORM is read lowercased, since PicoRuby's
    # takes uname's spelling ("arm64-Darwin") where CRuby's is "arm64-darwin24"
    def self.local
      @local ||= new(RUBY_PLATFORM.downcase)
    end

    def initialize(arch)
      if arch.is_a?(Platform)
        @cpu = arch.cpu
        @os = arch.os
        @version = arch.version
      elsif arch.is_a?(Array)
        @cpu = arch[0]
        @os = arch[1]
        @version = arch[2]
      elsif arch.is_a?(String)
        __parse(arch)
      else
        raise ArgumentError, "invalid argument #{arch.inspect}"
      end
    end

    def __parse(arch)
      arch = arch.sub(/-+\z/, "")
      dash = arch.index("-")
      cpu = dash ? arch[0, dash] : arch
      os = dash ? arch[(dash + 1)..-1] : nil
      cpu = "x86" if cpu =~ /i\d86/
      if os.nil?                 # a bare "java"
        os = cpu
        cpu = nil
      end
      @cpu = cpu
      @version = nil
      if (m = /aix-?(\d+)?/.match(os))
        @os = "aix"; @version = m[1]
      elsif os =~ /cygwin/
        @os = "cygwin"
      elsif (m = /darwin-?(\d+)?/.match(os))
        @os = "darwin"; @version = m[1]
      elsif (m = /freebsd-?(\d+)?/.match(os))
        @os = "freebsd"; @version = m[1]
      elsif "java" == os || "jruby" == os
        @os = "java"
      elsif (m = /\Ajava-?(\d+(\.\d+)*)?/.match(os))
        @os = "java"; @version = m[1]
      elsif (m = /linux-?(\w+)?/.match(os))
        @os = "linux"; @version = m[1]
      elsif os =~ /mingw32/
        @os = "mingw32"
      elsif (m = /mingw-?(\w+)?/.match(os))
        @os = "mingw"; @version = m[1]
      elsif (m = /(mswin\d+)([_-](\d+))?/.match(os))
        @os = m[1]; @version = m[3]
        @cpu = "x86" if @cpu.nil? && @os.end_with?("32")
      elsif os =~ /netbsdelf/
        @os = "netbsdelf"
      elsif (m = /openbsd-?(\d+\.\d+)?/.match(os))
        @os = "openbsd"; @version = m[1]
      elsif (m = /solaris-?(\d+\.\d+)?/.match(os))
        @os = "solaris"; @version = m[1]
      elsif os =~ /wasi/
        @os = "wasi"
      else
        @os = "unknown"
      end
    end

    def to_a
      [@cpu, @os, @version]
    end

    def to_s
      to_a.compact.join("-")
    end

    def ==(other)
      other.is_a?(Platform) && to_a == other.to_a
    end
    alias eql? ==

    def hash
      to_a.hash
    end

    # Whether a gem built for self runs on other: a nil or "universal" cpu
    # takes any, the os must agree, and a version on only one side (or
    # Linux's libc names) is no mismatch
    def ===(other)
      return nil unless other.is_a?(Platform)
      cpu = @cpu
      ocpu = other.cpu
      os = @os
      oos = other.os
      if ("universal" == cpu || "universal" == ocpu) && os.start_with?("mingw") && oos.start_with?("mingw")
        return true
      end
      cpu_ok = cpu.nil? || ocpu.nil? || "universal" == cpu || "universal" == ocpu ||
               cpu == ocpu || ("arm" == cpu && ocpu.start_with?("armv"))
      return false unless cpu_ok && os == oos
      v = @version
      ov = other.version
      if "linux" == os
        return true if __linux_version(v) == __linux_version(ov)
        return ["musl#{v}", "musleabi#{v}", "musleabihf#{v}"].include?(ov)
      end
      v.nil? || ov.nil? || v == ov
    end

    # A Linux version with its gnu prefix and eabi(hf) suffix gone, nil
    # when nothing is left: "gnu" and none are the same libc
    def __linux_version(v)
      return nil if v.nil?
      v = v.sub(/\Agnu/, "").sub(/eabi(hf)?\z/, "")
      v.empty? ? nil : v
    end

    def inspect
      "#<Gem::Platform #{to_s}>"
    end
  end

  # The RubyGems directories, from GEM_HOME and GEM_PATH as CRuby reads
  # them, and from Bundler's path where a Gemfile names one: home, where
  # gems go (GEM_HOME, else the first GEM_PATH entry, since PicoRuby has no
  # gem directory of its own), and path, every directory to look in
  class PathSupport
    attr_reader :home, :path

    def initialize(env = ENV)
      home = env["GEM_HOME"]
      home = nil if home && home.empty?
      path = []
      gem_path = env["GEM_PATH"]
      if gem_path
        entries = gem_path.split(":")
        i = 0
        n = entries.size
        while i < n
          e = entries[i]
          path << e unless e.empty? || path.include?(e)
          i += 1
        end
      end
      home ||= path[0]
      path << home if home && !path.include?(home)
      bundle_path = Gem.__bundle_path(env)
      if bundle_path
        dirs = Dir.glob("#{bundle_path}/ruby/*")
        i = 0
        n = dirs.size
        while i < n
          path << dirs[i] unless path.include?(dirs[i])
          i += 1
        end
      end
      @home = home
      @path = path
    end
  end

  class << self
    # The specs Gem.setup activated, by gem name
    def loaded_specs
      @loaded_specs ||= {}
    end

    # RubyGems activates an installed gem that has path. This gem activates
    # nothing after Gem.setup, which puts every gem of the lock on $LOAD_PATH
    # at once, so no gem is left to activate. IRB calls it when it looks for
    # a file of its own locale (irb/locale.rb).
    def try_activate(path)
      false
    end

    # The interpreter a program this one starts should run: the running
    # binary where picoruby-rbconfig knows it, else the command name
    def ruby
      Object.const_defined?(:RbConfig) ? RbConfig.ruby : "picoruby"
    end

    def ruby_version
      Version.new(RUBY_VERSION)
    end

    def win_platform?
      !(RUBY_PLATFORM =~ /mswin|mingw|cygwin/i).nil?
    end

    def platforms
      [Platform::RUBY, Platform.local]
    end

    def paths
      @paths ||= PathSupport.new(ENV)
    end

    # Gem.paths from these variables over the environment's
    def paths=(env)
      merged = {}
      keys = ["GEM_HOME", "GEM_PATH", "BUNDLE_PATH", "BUNDLE_GEMFILE", "BUNDLE_APP_CONFIG", "BUNDLE_USER_CONFIG", "HOME"]
      i = 0
      n = keys.size
      while i < n
        k = keys[i]
        merged[k] = env.key?(k) ? env[k] : ENV[k]
        i += 1
      end
      @paths = PathSupport.new(merged)
    end

    def path
      paths.path
    end

    def dir
      paths.home
    end

    # Bundler's path for the app: the app's .bundle/config first, then
    # BUNDLE_PATH, then the user's ~/.bundle/config, as Bundler orders its
    # settings; a relative one is the app's (the Gemfile's directory)
    def __bundle_path(env)
      gemfile = env["BUNDLE_GEMFILE"]
      root = nil
      if gemfile && !gemfile.empty?
        root = File.dirname(File.expand_path(gemfile))
      else
        lock = find_lockfile
        root = File.dirname(lock) if lock
      end
      value = nil
      if root
        app_config = env["BUNDLE_APP_CONFIG"]
        dir = app_config && !app_config.empty? ? File.expand_path(app_config, root) : File.join(root, ".bundle")
        value = __bundle_setting(File.join(dir, "config"), "BUNDLE_PATH")
      end
      value ||= env["BUNDLE_PATH"]
      value = nil if value && value.empty?
      unless value
        user = env["BUNDLE_USER_CONFIG"]
        home = env["HOME"]
        file = user && !user.empty? ? user : (home ? File.join(home, ".bundle", "config") : nil)
        value = __bundle_setting(file, "BUNDLE_PATH") if file
      end
      return nil if value.nil? || value.empty?
      File.expand_path(value, root || Dir.pwd)
    end

    # A setting of a Bundler config file (YAML of `KEY: "value"` lines)
    def __bundle_setting(file, key)
      return nil unless File.file?(file)
      lines = File.read(file).split("\n")
      prefix = "#{key}:"
      i = 0
      n = lines.size
      while i < n
        line = lines[i].strip
        i += 1
        next unless line.start_with?(prefix)
        value = line[prefix.size..-1].strip
        if 2 <= value.size && (('"' == value[0] && '"' == value[-1]) || ("'" == value[0] && "'" == value[-1]))
          value = value[1, value.size - 2]
        end
        return value
      end
      nil
    end

    # Forget the paths read from the environment, to read them again
    def clear_paths
      @paths = nil
    end
  end
end
