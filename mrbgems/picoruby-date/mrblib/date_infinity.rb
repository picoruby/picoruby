class Date
  # A number past every other one, or before them with a negative sign, to
  # end a range of dates with.
  class Infinity < Numeric
    def initialize(d = 1)
      @d = d <=> 0
    end

    def d
      @d
    end
    protected :d

    def zero?
      false
    end

    def finite?
      false
    end

    def infinite?
      @d == 0 ? nil : @d
    end

    def nan?
      @d == 0
    end

    def abs
      self.class.new
    end

    def -@
      self.class.new(-@d)
    end

    def +@
      self.class.new(@d)
    end

    def <=>(other)
      case other
      when Infinity then @d <=> other.d
      when Float::INFINITY then @d <=> 1
      when -Float::INFINITY then @d <=> -1
      # CRuby answers nil for a Date; mruby's Range#=== asks this way round
      when Numeric, Date then @d
      else
        return nil unless other.respond_to?(:coerce)
        pair = other.coerce(self)
        pair[0] <=> pair[1]
      end
    end

    def coerce(other)
      return [-@d, @d] if other.is_a?(Numeric)
      [Float(other), to_f]
    end

    def to_f
      return 0 if @d == 0
      0 < @d ? Float::INFINITY : -Float::INFINITY
    end
  end
end
