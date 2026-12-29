# Gem::Lockfile: a Gemfile.lock read as text. The format is line-based
# with indentation: a section name at the margin (GEM, PATH, GIT,
# PLATFORMS, DEPENDENCIES, CHECKSUMS, BUNDLED WITH, RUBY VERSION), the
# keys of a source two spaces in (remote:, revision:, specs:), a spec
# "name (version[-platform])" four spaces in, and its dependencies six.
# Nothing here touches the filesystem but Lockfile.load.
module Gem
  class Lockfile
    class Source
      attr_accessor :type, :remote, :revision, :branch, :tag, :ref, :glob
      attr_reader :specs

      def initialize(type)
        @type = type
        @remote = nil
        @revision = nil
        @branch = nil
        @tag = nil
        @ref = nil
        @glob = nil
        @specs = []
      end
    end

    class Spec
      attr_reader :name, :version, :platform, :dependencies, :source

      def initialize(name, version, platform, source)
        @name = name
        @version = version
        @platform = platform
        @dependencies = []
        @source = source
      end

      def full_name
        if Platform::RUBY == @platform
          "#{@name}-#{@version}"
        else
          "#{@name}-#{@version}-#{@platform}"
        end
      end
    end

    SOURCE_TYPES = { "GEM" => :gem, "PATH" => :path, "GIT" => :git }

    def self.load(path)
      parse(File.read(path), path)
    end

    def self.parse(text, path = nil)
      new(text, path)
    end

    attr_reader :path, :sources, :specs, :spec_names, :dependencies, :pinned, :platforms, :bundled_with, :ruby_version, :sections

    # Every line of a gem: one per platform where Bundler lists several
    # (nokogiri for aarch64-linux, arm64-darwin, x86_64-linux); specs[name]
    # is the first of them
    def variants(name)
      @variants[name] || []
    end

    def initialize(text, path = nil)
      @path = path
      @sources = []
      @specs = {}
      @variants = {}
      @spec_names = []
      @dependencies = {}
      @pinned = []
      @platforms = []
      @bundled_with = nil
      @ruby_version = nil
      @sections = []
      __parse(text)
    end

    # "name (a, b)" -> ["name", ["a", "b"]]; "name" -> ["name", []]
    def self.__name_and_requirements(line)
      m = /\A(\S+?)(?:\s+\(([^)]*)\))?\s*\z/.match(line)
      return [line, []] unless m
      reqs = m[2]
      [m[1], reqs ? reqs.split(", ") : []]
    end

    def __parse(text)
      lines = text.split("\n")
      section = nil
      source = nil
      spec = nil
      i = 0
      n = lines.size
      while i < n
        line = lines[i].chomp("\r")
        i += 1
        next if line.strip.empty?
        indent = line.size - line.lstrip.size
        if 0 == indent
          section = line.strip
          @sections << section
          type = SOURCE_TYPES[section]
          source = type ? Source.new(type) : nil
          @sources << source if source
          spec = nil
          next
        end
        body = line.strip
        case section
        when "GEM", "PATH", "GIT"
          if 2 == indent
            key, value = body.split(": ", 2)
            case key
            when "remote" then source.remote = value
            when "revision" then source.revision = value
            when "branch" then source.branch = value
            when "tag" then source.tag = value
            when "ref" then source.ref = value
            when "glob" then source.glob = value
            end
          elsif 4 == indent
            name, reqs = Lockfile.__name_and_requirements(body)
            version = reqs[0] || ""
            platform = Platform::RUBY
            dash = version.index("-")
            if dash
              platform = version[(dash + 1)..-1] || Platform::RUBY
              version = version[0, dash] || ""
            end
            spec = Spec.new(name, version, platform, source)
            source.specs << spec
            @specs[name] ||= spec
            (@variants[name] ||= []) << spec
            @spec_names << name unless @spec_names.include?(name)
          elsif 6 == indent && spec
            spec.dependencies << Lockfile.__name_and_requirements(body)
          end
        when "DEPENDENCIES"
          # a trailing "!" marks a dependency from a path or git source
          pinned = body.end_with?("!")
          body = body[0, body.size - 1] || body if pinned
          name, reqs = Lockfile.__name_and_requirements(body)
          @pinned << name if pinned
          @dependencies[name] = reqs
        when "PLATFORMS"
          @platforms << body
        when "BUNDLED WITH"
          @bundled_with ||= body
        when "RUBY VERSION"
          @ruby_version ||= body
        end
      end
      nil
    end
  end
end
