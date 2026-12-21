# Gem::Requirement as CRuby's: one or more "op version" constraints a
# Version satisfies or not. "~> 1.2" takes 1.2 up to, not including, 2.0.
module Gem
  class Requirement
    OPS = {
      "=" => ->(v, r) { v == r },
      "!=" => ->(v, r) { v != r },
      ">" => ->(v, r) { v > r },
      "<" => ->(v, r) { v < r },
      ">=" => ->(v, r) { v >= r },
      "<=" => ->(v, r) { v <= r },
      "~>" => ->(v, r) { v >= r && v.release < r.bump },
    }
    PATTERN = /\A\s*(=|!=|>=|<=|>|<|~>)?\s*(.+?)\s*\z/

    # A Requirement from Requirements, Strings, Versions or an Array of them
    def self.create(*inputs)
      return inputs[0] if 1 == inputs.size && inputs[0].is_a?(Requirement)
      new(*inputs)
    end

    def self.default
      new(">= 0")
    end

    # ["op", Version] for "op version", "version" (an "=") or a Version
    def self.parse(obj)
      return ["=", obj] if obj.is_a?(Version)
      m = PATTERN.match(obj.to_s)
      unless m && Version.correct?(m[2])
        raise ArgumentError, "Illformed requirement [#{obj.inspect}]"
      end
      [m[1] || "=", Version.new(m[2])]
    end

    attr_reader :requirements

    def initialize(*requirements)
      requirements = requirements.flatten.compact
      parsed = []
      i = 0
      n = requirements.size
      while i < n
        parsed << Requirement.parse(requirements[i])
        i += 1
      end
      parsed = [[">=", Version.new("0")]] if parsed.empty?
      @requirements = parsed
    end

    def satisfied_by?(version)
      version = Version.create(version)
      reqs = @requirements
      i = 0
      n = reqs.size
      while i < n
        op, req = reqs[i]
        return false unless OPS[op].call(version, req)
        i += 1
      end
      true
    end
    alias === satisfied_by?
    alias =~ satisfied_by?

    # The default requirement, ">= 0", which every version satisfies
    def none?
      reqs = @requirements
      1 == reqs.size && ">=" == reqs[0][0] && 0 == (reqs[0][1] <=> Version.new("0"))
    end

    def to_s
      reqs = @requirements
      out = []
      i = 0
      n = reqs.size
      while i < n
        out << "#{reqs[i][0]} #{reqs[i][1]}"
        i += 1
      end
      out.join(", ")
    end

    def ==(other)
      other.is_a?(Requirement) && to_s == other.to_s
    end

    def inspect
      "#<Gem::Requirement #{to_s.inspect}>"
    end
  end
end
