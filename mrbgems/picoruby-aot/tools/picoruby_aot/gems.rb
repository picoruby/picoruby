# Gem graph for picoruby-aot: which PicoRuby gems exist, what they require,
# where their Ruby sources and RBS signatures live.
#
# This runs on the host under CRuby at build time. It never touches the
# target.

require "set"

module PicorubyAot
  class GemInfo
    attr_reader :name, :dir, :rbfiles, :sigfiles
    attr_accessor :require_name, :deps

    def initialize(dir, name: nil)
      @dir = File.realpath(dir)
      @name = name || File.basename(dir)
      rake = File.exist?(rakefile) ? File.read(rakefile) : ""
      @require_name = rake[/require_name\s*=\s*['"]([^'"]+)/, 1] || @name.sub(/\Apicoruby-/, "")
      @rbfiles = Dir.glob("#{@dir}/mrblib/**/*.rb").sort
      @sigfiles = Dir.glob("#{@dir}/sig/**/*.rbs").sort
      @deps = rake.scan(/add_dependency\s+['"]([^'"]+)['"]/).flatten.uniq
    end

    def rakefile
      "#{@dir}/mrbgem.rake"
    end

    def pure_ruby?
      !Dir.exist?("#{@dir}/src")
    end

    def to_s
      name
    end
  end

  class GemGraph
    attr_reader :gems

    def initialize(mrbgems_dir)
      @mrbgems_dir = File.realpath(mrbgems_dir)
      @gems = {}
      Dir.glob("#{@mrbgems_dir}/picoruby-*/").sort.each do |d|
        g = GemInfo.new(d)
        @gems[g.name] = g
      end
    end

    def add_build_gems(gems)
      gems.filter_map do |e|
        dir = File.realpath(e["dir"])
        g = @gems[e["name"]]
        next if dir.start_with?("#{@mrbgems_dir}/") && !e["name"].start_with?("picoruby-")
        g = @gems[e["name"]] = GemInfo.new(dir, name: e["name"]) unless g&.dir == dir
        g.deps = e["deps"]
        g.require_name = e["require_name"] if e["require_name"]
        g
      end
    end

    def [](name)
      @gems[name] or raise ArgumentError, "unknown gem: #{name}"
    end

    def each(&blk)
      @gems.values.each(&blk)
    end

    # The gem and every PicoRuby gem it depends on, transitively.
    # Upstream mruby gems (mruby-*) under mrbgems/ are not in the graph and are skipped.
    def closure(name)
      seen = Set.new
      queue = [name]
      until queue.empty?
        n = queue.shift
        next if seen.include?(n)
        next unless @gems.key?(n)
        seen << n
        queue.concat(@gems[n].deps)
      end
      seen.map { |n| @gems[n] }
    end

    def by_require_name(req)
      @gems.values.find { |g| g.require_name == req }
    end
  end
end
