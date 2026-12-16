# Gem::Dependency: a gem named with a Requirement, as a spec lists them
module Gem
  class Dependency
    attr_reader :name, :requirement, :type

    def initialize(name, *requirements, type: :runtime)
      @name = name.to_s
      @requirement = Requirement.create(*requirements)
      @type = type
    end

    def match?(name, version)
      @name == name.to_s && @requirement.satisfied_by?(version)
    end

    def to_s
      "#{@name} (#{@requirement})"
    end

    def inspect
      "#<Gem::Dependency #{to_s}>"
    end
  end
end
