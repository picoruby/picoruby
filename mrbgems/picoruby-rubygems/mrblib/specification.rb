# Gem::Specification, as much of it as a Gemfile.lock knows: name,
# version, platform, dependencies, where the gem is and what it puts on
# the load path. The loaded ones are Gem.loaded_specs, which Gem.setup
# fills; Specification.find_by_name reads them.
module Gem
  class Specification
    attr_accessor :name, :version, :platform, :dependencies, :gem_dir, :require_paths, :source, :loaded_from
    attr_writer :default_gem
    alias full_gem_path gem_dir
    alias full_gem_path= gem_dir=

    def initialize(name = nil, version = nil)
      @name = name
      @version = Version.create(version)
      @platform = Platform::RUBY
      @dependencies = []
      @gem_dir = nil
      @require_paths = ["lib"]
      @source = nil
      @loaded_from = nil
      @default_gem = false
      yield self if block_given?
    end

    # "name-version", and "-platform" for a platform-specific gem
    def full_name
      platform = @platform
      if platform.nil? || Platform::RUBY == platform
        "#{@name}-#{@version}"
      else
        "#{@name}-#{@version}-#{platform}"
      end
    end

    # Whether the gem is one of the Ruby's default gems, its files in
    # rubylibdir rather than a gem directory of its own
    def default_gem?
      @default_gem ? true : false
    end

    def full_require_paths
      dir = @gem_dir
      return [] unless dir
      paths = @require_paths
      out = []
      i = 0
      n = paths.size
      while i < n
        out << File.join(dir, paths[i])
        i += 1
      end
      out
    end

    def runtime_dependencies
      @dependencies
    end

    def add_dependency(name, *requirements)
      @dependencies << Dependency.new(name, *requirements)
    end
    alias add_runtime_dependency add_dependency

    def ==(other)
      other.is_a?(Specification) && full_name == other.full_name
    end

    def to_s
      "#<Gem::Specification name=#{@name.inspect} version=#{@version.to_s.inspect}>"
    end
    alias inspect to_s

    class << self
      # The loaded spec of name whose version satisfies the requirements;
      # Gem::MissingSpecError for a name not loaded, MissingSpecVersionError
      # for a version that does not satisfy
      def find_by_name(name, *requirements)
        name = name.to_s
        spec = Gem.loaded_specs[name]
        requirement = Requirement.create(*requirements)
        if spec.nil?
          raise __missing(MissingSpecError, name, requirement)
        end
        unless requirement.satisfied_by?(spec.version)
          raise __missing(MissingSpecVersionError, name, requirement)
        end
        spec
      end

      def find_all_by_name(name, *requirements)
        spec = Gem.loaded_specs[name.to_s]
        return [] if spec.nil?
        Requirement.create(*requirements).satisfied_by?(spec.version) ? [spec] : []
      end

      def to_a
        Gem.loaded_specs.values
      end

      # The loaded specs, one per name, so each is the latest of its name.
      # RubyGems answers the installed ones; IRB takes their require paths
      # for the completion of require.
      def latest_specs(prerelease = false)
        specs = to_a
        prerelease ? specs : specs.reject { |s| s.version.prerelease? }
      end

      def each(&block)
        # the loaded specs, as RubyGems enumerates them
        to_a.each(&block)
        self
      end

      def reset
        Gem.loaded_specs.clear
      end

      def __missing(klass, name, requirement)
        e = klass.new("Could not find '#{name}' (#{requirement}) among #{Gem.loaded_specs.size} total gem(s)")
        e.name = name
        e.requirement = requirement
        e
      end
    end
  end
end
