# Gem.setup: the gems of a Gemfile.lock on $LOAD_PATH, from a RubyGems
# directory (Gem.paths, GEM_PATH), the way bundler/setup leaves them for
# pure-Ruby gems. Each spec's directory is found by its source (a
# rubygems gem under gems/, a path source by its gemspec, a git source
# under bundler/gems/), its require paths are read from the installed
# gemspec, and the directories that exist go to the front of the load
# path in the lock's order. Nothing here hooks require.
module Gem
  class << self
    # The lock a program would run with: BUNDLE_GEMFILE's, else the
    # Gemfile.lock (or gems.locked) of dir or a directory above it
    def find_lockfile(dir = Dir.pwd)
      gemfile = ENV["BUNDLE_GEMFILE"]
      if gemfile && !gemfile.empty?
        lock = "#{gemfile}.lock"
        return lock if File.file?(lock)
      end
      dir = File.expand_path(dir)
      while true
        lock = File.join(dir, "Gemfile.lock")
        return lock if File.file?(lock)
        lock = File.join(dir, "gems.locked")
        return lock if File.file?(lock)
        parent = File.dirname(dir)
        return nil if parent == dir
        dir = parent
      end
    end

    # Put the lock's gems on the load path. lockfile is a path or a
    # Lockfile; gem_path the RubyGems directories to look in. A gem found
    # in none raises Gem::MissingSpecError, or is skipped and listed in
    # Gem.skipped_specs with strict: false, or when no gem in use needs it
    # (__needed_names). Returns Gem.loaded_specs; a second call with the
    # same lock does nothing.
    def setup(lockfile = Gem.find_lockfile, gem_path = Gem.path, strict: true)
      raise ArgumentError, "no Gemfile.lock found" if lockfile.nil?
      lock = lockfile.is_a?(Lockfile) ? lockfile : Lockfile.load(lockfile)
      done = (@setup_locks ||= [])
      key = lock.path || lock.object_id.to_s
      return loaded_specs if done.include?(key)
      names = lock.spec_names
      dirs = []
      default_dirs = []
      needed = nil
      i = 0
      n = names.size
      while i < n
        variants = __ordered_variants(lock.variants(names[i]))
        i += 1
        spec = variants[0]
        found = nil
        full_paths = nil
        require_paths = nil
        j = 0
        m = variants.size
        while j < m && found.nil?
          candidate = __gem_dir_for(variants[j], lock, gem_path)
          if candidate
            if candidate[2]
              # a default gem: its files are in rubylibdir
              require_paths = ["."]
              full_paths = [candidate[0]]
            else
              require_paths = __require_paths_for(candidate[0], variants[j], candidate[1])
              full_paths = __existing_dirs(candidate[0], require_paths)
            end
            found = candidate
            spec = variants[j]
          end
          j += 1
        end
        if found.nil?
          needed ||= __needed_names(lock, gem_path) if strict
          unless needed&.include?(spec.name)
            skipped_specs << spec.full_name
            next
          end
          e = MissingSpecError.new("Could not find #{spec.full_name} in locally installed gems (#{lock.path || "Gemfile.lock"})")
          e.name = spec.name
          e.requirement = Requirement.new("= #{spec.version}")
          raise e
        end
        dir = found[0]
        target = found[2] ? default_dirs : dirs
        j = 0
        m = full_paths.size
        while j < m
          full = full_paths[j]
          target << full unless target.include?(full) || $LOAD_PATH.include?(full)
          j += 1
        end
        s = __specification_for(spec, dir, require_paths, lock)
        s.default_gem = found[2]
        loaded_specs[spec.name] = s
      end
      # rubylibdir after the installed gems, as on CRuby's load path, so that
      # a newer version installed as a gem comes before the default one
      i = 0
      n = default_dirs.size
      while i < n
        dirs << default_dirs[i] unless dirs.include?(default_dirs[i])
        i += 1
      end
      # to the front, in the lock's order; one at a time from the last, since
      # mruby splats at most 32 arguments and a lock has more directories
      i = dirs.size - 1
      while 0 <= i
        $LOAD_PATH.unshift(dirs[i])
        i -= 1
      end
      done << key
      loaded_specs
    end

    # The specs Gem.setup passed over, by full name
    def skipped_specs
      @skipped_specs ||= []
    end

    def __reset_setup
      @setup_locks = nil
      @skipped_specs = nil
    end

    # The names of the gems in use: the Gemfile's own, and what the line of
    # each one that is installed depends on. The lock also lists what only
    # other platforms' lines need: nokogiri's "ruby" line needs
    # mini_portile2, which Bundler leaves out beside a precompiled nokogiri.
    def __needed_names(lock, gem_path)
      names = lock.dependencies.keys
      i = 0
      while i < names.size   # grows as it goes
        variants = __ordered_variants(lock.variants(names[i]))
        i += 1
        spec = variants[0]
        next if spec.nil?
        j = 0
        m = variants.size
        while j < m
          if __gem_dir_for(variants[j], lock, gem_path)
            spec = variants[j]
            break
          end
          j += 1
        end
        deps = spec.dependencies
        j = 0
        m = deps.size
        while j < m
          name = deps[j][0]
          names << name unless names.include?(name)
          j += 1
        end
      end
      names
    end

    # A gem's platform lines in the order to try them: the ones that run
    # here (Platform#=== against Platform.local, as RubyGems matches them,
    # so that a lock's "x86_64-linux-gnu" counts on "x86_64-Linux"), then
    # "ruby", then the rest; the first whose directory exists is taken
    def __ordered_variants(variants)
      local = Platform.local
      mine = []
      ruby = []
      rest = []
      i = 0
      n = variants.size
      while i < n
        v = variants[i]
        platform = v.platform
        if Platform::RUBY == platform
          ruby << v
        elsif Platform.new(platform) === local
          mine << v
        else
          rest << v
        end
        i += 1
      end
      mine + ruby + rest
    end

    # The directories of require_paths under dir that exist
    def __existing_dirs(dir, require_paths)
      out = []
      i = 0
      n = require_paths.size
      while i < n
        full = File.join(dir, require_paths[i])
        out << full if Dir.exist?(full) && !out.include?(full)
        i += 1
      end
      out
    end

    # [directory, gem_home, default] of a lock spec, or nil; gem_home is the
    # RubyGems directory that holds it (nil for a path source). A default
    # gem (its gemspec under specifications/default/) has its files in the
    # Ruby's rubylibdir, lib/ruby/<version> beside lib/ruby/gems/<version>,
    # and that is its directory, with default true
    def __gem_dir_for(spec, lock, gem_path)
      source = spec.source
      case source.type
      when :gem
        full_name = spec.full_name
        i = 0
        n = gem_path.size
        while i < n
          home = gem_path[i]
          i += 1
          if File.file?(File.join(home, "specifications", "default", "#{full_name}.gemspec"))
            rubylibdir = File.join(File.dirname(File.dirname(home)), File.basename(home))
            return [rubylibdir, home, true] if Dir.exist?(rubylibdir)
          end
          dir = File.join(home, "gems", full_name)
          return [dir, home, false] if Dir.exist?(dir)
        end
        nil
      when :path
        remote = source.remote.to_s
        base = lock.path ? File.dirname(lock.path) : Dir.pwd
        root = File.expand_path(remote, base)
        dir = __path_gem_dir(root, spec.name)
        dir ? [dir, nil, false] : nil
      when :git
        remote = source.remote.to_s
        revision = source.revision.to_s
        name = File.basename(remote, ".git")
        i = 0
        n = gem_path.size
        while i < n
          root = File.join(gem_path[i], "bundler", "gems", "#{name}-#{revision[0, 12]}")
          if Dir.exist?(root)
            dir = __path_gem_dir(root, spec.name)
            return [dir, gem_path[i], false] if dir
          end
          i += 1
        end
        nil
      end
    end

    # A gem's directory under a path or git checkout: root/name when it
    # has its own gemspec there (a repository of several gems), else root
    # itself when the gemspec is at the root
    def __path_gem_dir(root, name)
      nested = File.join(root, name)
      return nested if File.file?(File.join(nested, "#{name}.gemspec"))
      return root if File.file?(File.join(root, "#{name}.gemspec"))
      nil
    end

    # The require paths of a gem: from the installed gemspec's
    # `require_paths = [...]` line (RubyGems writes one), else from the
    # gem's own gemspec where it is a literal, else ["lib"]
    def __require_paths_for(dir, spec, gem_home)
      candidates = []
      candidates << File.join(gem_home, "specifications", "#{spec.full_name}.gemspec") if gem_home
      candidates << File.join(dir, "#{spec.name}.gemspec")
      i = 0
      n = candidates.size
      while i < n
        file = candidates[i]
        i += 1
        next unless File.file?(file)
        paths = __require_paths_in(File.read(file))
        return paths if paths
      end
      ["lib"]
    end

    # The literal require paths a gemspec text names, or nil
    def __require_paths_in(text)
      m = /^\s*\w+\.require_paths\s*=\s*\[([^\]]*)\]/.match(text)
      if m
        items = m[1].scan(/"([^"]*)"|'([^']*)'/)
        out = []
        i = 0
        n = items.size
        while i < n
          out << (items[i][0] || items[i][1])
          i += 1
        end
        return out unless out.empty?
      end
      m = /^\s*\w+\.require_path\s*=\s*["']([^"']*)["']/.match(text)
      return [m[1]] if m
      nil
    end

    def __specification_for(lock_spec, dir, require_paths, lock)
      s = Specification.new(lock_spec.name, lock_spec.version)
      s.platform = lock_spec.platform
      s.gem_dir = dir
      s.require_paths = require_paths
      s.source = lock_spec.source.type
      s.loaded_from = lock.path
      deps = lock_spec.dependencies
      i = 0
      n = deps.size
      while i < n
        s.add_dependency(deps[i][0], *deps[i][1])
        i += 1
      end
      s
    end
  end
end
