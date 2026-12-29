# Gem::Version as CRuby's: a version string compared segment by segment,
# a letter segment (a prerelease tag) sorting before a number, and the
# "-" of a tag read as ".pre.".
module Gem
  class Version
    include Comparable

    PATTERN = /\A\s*[0-9]+(\.[0-9a-zA-Z]+)*(-[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?\s*\z/

    def self.correct?(version)
      !(version.to_s =~ PATTERN).nil?
    end

    # A Version from a Version, a String, or nil (nil)
    def self.create(input)
      case input
      when Version then input
      when nil then nil
      else new(input)
      end
    end

    def initialize(version)
      version = version.to_s.strip
      unless Version.correct?(version)
        raise ArgumentError, "Malformed version number string #{version}"
      end
      @version = version.gsub("-", ".pre.")
      @segments = nil
      @canonical_segments = nil
    end

    attr_reader :version
    alias to_s version

    # The parts: Integers for the numbers, Strings for the tags
    def segments
      segments = @segments
      return segments if segments
      parts = @version.scan(/[0-9]+|[a-z]+/i)
      segments = []
      i = 0
      n = parts.size
      while i < n
        part = parts[i]
        segments << (part =~ /\A[0-9]+\z/ ? part.to_i : part)
        i += 1
      end
      @segments = segments
    end

    def prerelease?
      segs = segments
      i = 0
      n = segs.size
      while i < n
        return true if segs[i].is_a?(String)
        i += 1
      end
      false
    end

    # The numbers before the first tag
    def __numeric_prefix
      segs = segments
      out = []
      i = 0
      n = segs.size
      while i < n
        seg = segs[i]
        break unless seg.is_a?(Integer)
        out << seg
        i += 1
      end
      out
    end

    def release
      return self unless prerelease?
      segs = __numeric_prefix
      Version.new(segs.empty? ? "0" : segs.join("."))
    end

    def bump
      segs = __numeric_prefix
      segs.pop if 1 < segs.size
      segs[-1] = segs[-1] + 1
      Version.new(segs.join("."))
    end

    # The segments with the zeros that do not count gone, as CRuby has
    # them: trailing ones after a dot or a tag ("1.0.0" is [1], "1.a.0" is
    # [1, "a"]) and, in a prerelease, the ones just before its first tag
    # ("1.0.0.a" is [1, "a"]); two versions with the same are equal
    def canonical_segments
      canonical = @canonical_segments
      return canonical if canonical
      s = @version
      n = s.size
      # the trailing run of "." and "0", cut where a dot or a letter precedes
      k = n
      k -= 1 while 0 < k && ("." == s[k - 1] || "0" == s[k - 1])
      i = k
      while i < n
        if 0 < i && ("." == s[i - 1] || s[i - 1] =~ /[a-zA-Z]/)
          s = s[0, i]
          n = i
          break
        end
        i += 1
      end
      if prerelease?
        # the first run of "0" and "." at the start or after a dot that runs
        # into a letter
        i = 0
        while i < n
          if (0 == i || "." == s[i - 1]) && ("0" == s[i] || "." == s[i])
            j = i
            j += 1 while j < n && ("0" == s[j] || "." == s[j])
            if j < n && s[j] =~ /[a-zA-Z]/
              s = s[0, i] + s[j..-1]
              break
            end
            i = j
          else
            i += 1
          end
        end
      end
      parts = s.scan(/[0-9]+|[a-z]+/i)
      canonical = []
      i = 0
      n = parts.size
      while i < n
        part = parts[i]
        canonical << (part =~ /\A[0-9]+\z/ ? part.to_i : part)
        i += 1
      end
      @canonical_segments = canonical
    end

    def approximate_recommendation
      return ">= #{@version}" if prerelease?
      segs = __numeric_prefix
      segs = segs[0, 2]
      segs << 0 while segs.size < 2
      "~> #{segs.join(".")}"
    end

    # As CRuby compares: by canonical segments, a tag sorting before a
    # number (1.0.a < 1.0), and what one side has beyond the other counting
    # only where it is not zero; a String that is no version answers nil
    def <=>(other)
      if other.is_a?(String)
        return nil unless Version.correct?(other)
        other = Version.new(other)
      end
      return nil unless other.is_a?(Version)
      return 0 if @version == other.version
      a = canonical_segments
      b = other.canonical_segments
      return 0 if a == b
      asize = a.size
      bsize = b.size
      limit = asize < bsize ? asize : bsize
      i = 0
      while i < limit
        x = a[i]
        y = b[i]
        i += 1
        next if x == y
        return -1 if x.is_a?(String) && y.is_a?(Integer)
        return 1 if x.is_a?(Integer) && y.is_a?(String)
        return x <=> y
      end
      while i < asize
        return -1 if a[i].is_a?(String)
        return 1 unless 0 == a[i]
        i += 1
      end
      while i < bsize
        return 1 if b[i].is_a?(String)
        return -1 unless 0 == b[i]
        i += 1
      end
      0
    end

    def eql?(other)
      other.is_a?(Version) && @version == other.version
    end

    def hash
      @version.hash
    end

    def inspect
      "#<Gem::Version #{@version.inspect}>"
    end
  end
end
