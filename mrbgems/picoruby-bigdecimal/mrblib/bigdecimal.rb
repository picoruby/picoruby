# BigDecimal, as CRuby's bigdecimal 4.1, in Ruby over Integer.
#
# A finite value is @sign * @coef * 10**@exp: @coef is an Integer without
# trailing zeros (0 for zero, whose @exp is 0), and @sign is 1 or -1, zeros
# included. NaN and the infinities have @special set to :nan or :inf.
class BigDecimal < Numeric
  ROUND_MODE      = 256
  ROUND_UP        = 1
  ROUND_DOWN      = 2
  ROUND_HALF_UP   = 3
  ROUND_HALF_DOWN = 4
  ROUND_CEILING   = 5
  ROUND_FLOOR     = 6
  ROUND_HALF_EVEN = 7

  EXCEPTION_ALL        = 255
  EXCEPTION_NaN        = 2
  EXCEPTION_INFINITY   = 1
  EXCEPTION_UNDERFLOW  = 4
  EXCEPTION_OVERFLOW   = 1
  EXCEPTION_ZERODIVIDE = 16

  SIGN_NaN               = 0
  SIGN_POSITIVE_ZERO     = 1
  SIGN_NEGATIVE_ZERO     = -1
  SIGN_POSITIVE_FINITE   = 2
  SIGN_NEGATIVE_FINITE   = -2
  SIGN_POSITIVE_INFINITE = 3
  SIGN_NEGATIVE_INFINITE = -3

  BASE = 1000000000
  VERSION = "4.1.3"

  # BigDecimal.mode and BigDecimal.limit: for the whole program, not per
  # thread as in CRuby
  @rounding_mode = ROUND_HALF_UP
  @exception_mode = 0
  @limit = 0

  class << self
    alias __alloc allocate
    undef_method :new

    def allocate
      raise TypeError, "allocator undefined for BigDecimal"
    end

    def __rounding_mode
      @rounding_mode
    end

    def __exception_mode
      @exception_mode
    end

    def __limit
      @limit
    end
  end

  # Ten, boxed: a compiled method (picoruby-aot) computes 10 ** n of a
  # literal in 64 bits, and a coefficient grows past them
  TEN = 10
  # whether a Float keeps a double's 53 bits (word boxing on a 32-bit
  # target cuts them)
  # (to_r at run time: the compiler folds arithmetic on literals as doubles)
  FLOAT_EXACT = 0.1.to_r == Rational(3602879701896397, 36028797018963968)

  def self.__pow10(n)
    TEN ** n
  end

  # sign * coef * 10**exp; nd, when the caller knows it, is the number of
  # digits of coef
  def self.__make(sign, coef, exp, nd = nil)
    if coef == 0
      exp = 0
      nd = 0
    elsif coef % 10 == 0
      # trailing zeros: one by one for a few, by the digits for more
      z = 0
      while z < 16 && coef % 10 == 0
        coef /= 10
        z += 1
      end
      if z == 16 && coef % 10 == 0
        s = coef.to_s
        len = s.bytesize
        more = 0
        more += 1 while s.getbyte(len - 1 - more) == 48
        coef /= __pow10(more)
        z += more
      end
      exp += z
      nd -= z if nd
    end
    obj = __alloc
    obj.__set(sign, coef, exp, nil, nd || __ndigits(coef))
    obj
  end

  # the number of digits of n >= 0, without the cost of n.to_s on a long
  # one: from its bit length, then a power of ten or two
  def self.__ndigits(n)
    return n.to_s.bytesize if n < 1000000000000000000
    # (bits - 1) * log10(2), from below
    d = (n.bit_length - 1) * 30102999566 / 100000000000
    while n >= __pow10(d)
      d += 1
    end
    d
  end

  # NaN (sym :nan) or an infinity (:inf) of the sign, unless the exception
  # mode says to raise
  def self.__special(sym, sign)
    mode = @exception_mode
    if sym == :nan
      if mode & EXCEPTION_NaN != 0
        raise FloatDomainError, "Computation results in 'NaN' (Not a Number)"
      end
    elsif mode & EXCEPTION_INFINITY != 0
      raise FloatDomainError, "Computation results in '#{sign < 0 ? "-" : ""}Infinity'"
    end
    obj = __alloc
    obj.__set(sign, 0, 0, sym, 0)
    obj
  end

  # sign * coef * 10**exp rounded to digits significant digits in mode;
  # digits <= 0 keeps it exact. nd: the digits of coef, when known
  def self.__round(sign, coef, exp, digits, mode, nd = nil)
    nd ||= __ndigits(coef)
    return __make(sign, coef, exp, nd) if digits <= 0 || nd <= digits
    drop = nd - digits
    unit = __pow10(drop)
    q = coef / unit
    r = coef % unit
    return __make(sign, q, exp + drop, digits) unless __round_up?(sign, q, r, unit, mode)
    q += 1
    # 99..9 + 1 has one digit more
    __make(sign, q, exp + drop, q >= __pow10(digits) ? digits + 1 : digits)
  end

  # whether q, with r of unit left over, goes up to q + 1
  def self.__round_up?(sign, q, r, unit, mode)
    return false if r == 0
    case mode
    when ROUND_UP then true
    when ROUND_DOWN then false
    when ROUND_HALF_UP then r * 2 >= unit
    when ROUND_HALF_DOWN then r * 2 > unit
    when ROUND_HALF_EVEN
      h = r * 2
      h > unit || (h == unit && q.odd?)
    when ROUND_CEILING then sign > 0
    when ROUND_FLOOR then sign < 0
    else false
    end
  end

  # sign * num / den * 10**exp rounded to digits significant digits in
  # mode; nnum and nden: the digits of num and den, when known
  def self.__round_ratio(sign, num, den, exp, digits, mode, nnum = nil, nden = nil)
    return __make(sign, 0, 0) if num == 0
    nnum ||= __ndigits(num)
    nden ||= __ndigits(den)
    k = digits + nden - nnum + 1
    k = 0 if k < 0
    n = num * __pow10(k)
    q = n / den
    # n has nnum + k digits, so q has that less nden, or one more
    nq = nnum + k - nden
    nq += 1 if q >= __pow10(nq)
    nq = 1 if nq < 1
    # one more digit, nonzero when anything is left: it decides a tie
    q = q * 10 + (n % den == 0 ? 0 : 1)
    __round(sign, q, exp - k - 1, digits, mode, nq + 1)
  end

  # value: a String; strict: raise rather than read a prefix
  def self.__parse(str, strict)
    s = str.strip
    len = s.bytesize
    i = 0
    sign = 1
    c = s.getbyte(0)
    if c == 43 || c == 45 # + -
      sign = -1 if c == 45
      i = 1
    end
    rest = s.byteslice(i, len - i)
    return __special(:inf, sign) if rest == "Infinity"
    return __special(:nan, 1) if i == 0 && s == "NaN"
    int_end = __digits_end(s, i, len)
    int_s = s.byteslice(i, int_end - i) || ""
    i = int_end
    frac_s = ""
    if i < len && s.getbyte(i) == 46 # .
      frac_end = __digits_end(s, i + 1, len)
      frac_s = s.byteslice(i + 1, frac_end - i - 1) || ""
      i = frac_end if !int_s.empty? || !frac_s.empty?
    end
    if int_s.empty? && frac_s.empty?
      raise ArgumentError, "invalid value for BigDecimal(): #{str.inspect}" if strict
      return __make(1, 0, 0)
    end
    exp = 0
    if i < len
      c = s.getbyte(i)
      if c == 101 || c == 69 || c == 100 || c == 68 # e E d D
        j = i + 1
        esign = 1
        c = s.getbyte(j)
        if c == 43 || c == 45
          esign = -1 if c == 45
          j += 1
        end
        k = j
        while k < len
          break unless __digit?(s.getbyte(k))
          k += 1
        end
        if k > j
          exp = s.byteslice(j, k - j).to_s.to_i * esign
          i = k
        end
      end
    end
    if strict && i != len
      raise ArgumentError, "invalid value for BigDecimal(): #{str.inspect}"
    end
    digits = (int_s + frac_s).delete("_")
    exp -= frac_s.delete("_").bytesize
    # trailing zeros go into the exponent before the digits become an Integer
    len = digits.bytesize
    z = 0
    z += 1 while z < len && digits.getbyte(len - 1 - z) == 48
    if z > 0
      digits = digits.byteslice(0, len - z).to_s
      exp += z
    end
    __make(sign, digits.to_i, exp)
  end

  # the end of the digits from i: a "_" counts between digits and at the end
  def self.__digits_end(s, i, len)
    while i < len
      c = s.getbyte(i) || 0
      if 48 <= c && c <= 57
        i += 1
      elsif c == 95 && i > 0 && __digit?(s.getbyte(i - 1))
        n = s.getbyte(i + 1)
        if n.nil? || __digit?(n)
          i += 1
        else
          break
        end
      else
        break
      end
    end
    i
  end

  def self.__digit?(c)
    !c.nil? && 48 <= c && c <= 57
  end

  def self.__from_float(f, prec)
    return __special(:nan, 1) if f.nan?
    return __special(:inf, f < 0 ? -1 : 1) if f.infinite?
    return __make(1.0 / f < 0 ? -1 : 1, 0, 0) if f == 0.0
    raise ArgumentError, "precision too large." if prec > 16
    sign = f < 0 ? -1 : 1
    # the shortest digits that read back as f, as CRuby takes them
    s = (f < 0 ? -f : f).to_s
    e = 0
    epos = s.index("e")
    if epos
      e = s.byteslice(epos + 1, s.bytesize - epos - 1).to_s.to_i
      s = s.byteslice(0, epos).to_s
    end
    dot = s.index(".") || s.bytesize
    int_s = s.byteslice(0, dot).to_s
    frac_s = s.byteslice(dot + 1, s.bytesize - dot - 1) || ""
    frac_s = "" if frac_s == "0"
    coef = (int_s + frac_s).to_i
    exp = e - frac_s.bytesize
    if prec >= 15 && FLOAT_EXACT
      # the binary value itself rounded half to even, as CRuby's dtoa does
      # (with a Float cut short those digits are noise: the shortest digits
      # serve better)
      r = (f < 0 ? -f : f).to_r
      return __round_ratio(sign, r.numerator, r.denominator, 0, prec, ROUND_HALF_EVEN)
    end
    if prec == 0
      # at most 16 digits, cut off
      nd = coef.to_s.bytesize
      if nd > 16
        drop = nd - 16
        coef /= __pow10(drop)
        exp += drop
      end
      __make(sign, coef, exp)
    else
      __round(sign, coef, exp, prec, ROUND_HALF_EVEN)
    end
  end

  # value to a BigDecimal; prec nil when it was not given
  def self.__convert(value, prec)
    if prec && prec < 0
      raise ArgumentError, "negative precision"
    end
    case value
    when BigDecimal
      value
    when Integer
      value < 0 ? __make(-1, -value, 0) : __make(1, value, 0)
    when Float
      __from_float(value, prec || 0)
    when Rational
      raise ArgumentError, "can't omit precision for a Rational." if prec.nil?
      __from_ratio(value.numerator, value.denominator, prec)
    when String
      __parse(value, true)
    else
      name = value.nil? ? "nil" : value.class.to_s
      raise TypeError, "can't convert #{name} into BigDecimal"
    end
  end

  # num / den to prec digits, 0 meaning as BigDecimal#/ would keep
  def self.__from_ratio(num, den, prec)
    sign = 1
    if num < 0
      sign = -1
      num = -num
    end
    digits = prec
    if digits == 0
      a = __make(1, num, 0).precision
      b = __make(1, den, 0).precision
      digits = (a > b ? a : b) + 16
      digits = 32 if digits < 32
    end
    __round_ratio(sign, num, den, 0, digits, @rounding_mode)
  end

  def self.interpret_loosely(str)
    __parse(str.to_s, false)
  end

  def __set(sign, coef, exp, special, nd)
    @sign = sign
    @coef = coef
    @exp = exp
    @special = special
    @nd = nd
    freeze
  end

  # the number of digits of the coefficient
  def __nd
    @nd
  end

  def __sign
    @sign
  end

  def __coef
    @coef
  end

  def __exp
    @exp
  end

  def __special
    @special
  end

  def nan?
    @special == :nan
  end

  def infinite?
    return nil unless @special == :inf
    @sign
  end

  def finite?
    @special.nil?
  end

  def zero?
    @special.nil? && @coef == 0
  end

  def nonzero?
    zero? ? nil : self
  end

  def negative?
    @special != :nan && @sign < 0 && (!@special.nil? || @coef != 0)
  end

  def positive?
    @special != :nan && @sign > 0 && (!@special.nil? || @coef != 0)
  end

  def sign
    special = @special
    return SIGN_NaN if special == :nan
    return @sign * 3 if special == :inf
    return @sign if @coef == 0
    @sign * 2
  end

  # self = 0.DIGITS * 10**exponent
  def exponent
    return 0 if !@special.nil? || @coef == 0
    @nd + @exp
  end

  def scale
    exp = @exp
    return 0 if !@special.nil? || exp >= 0
    -exp
  end

  def precision
    return 0 unless finite?
    e = exponent
    (e > 0 ? e : 0) + scale
  end

  def precision_scale
    [precision, scale]
  end

  def n_significant_digits
    return 0 if !@special.nil? || @coef == 0
    @nd
  end

  # to_s -> "0.15e1"; to_s("F") -> "1.5"; a leading "+" or " " marks a
  # positive value; a number groups the digits by that many with spaces (in
  # "F" the integer part from the point leftward), as does an Integer
  def to_s(*args)
    if args.size > 1
      raise ArgumentError, "wrong number of arguments (given #{args.size}, expected 0..1)"
    end
    plus = ""
    float = false
    group = 0
    unless args.empty?
      fmt = args[0]
      if fmt.is_a?(Integer)
        raise ArgumentError, "argument must be positive" if fmt <= 0
        group = fmt
      elsif fmt.is_a?(String)
        i = 0
        len = fmt.bytesize
        while i < len
          c = fmt.getbyte(i) || 0
          if c == 43 # +
            plus = "+"
          elsif c == 32
            plus = " "
          elsif c == 70 || c == 102 # F f
            float = true
          elsif 48 <= c && c <= 57
            group = group * 10 + (c - 48)
          end
          i += 1
        end
      else
        name = fmt.nil? ? "nil" : fmt.class.to_s
        raise TypeError, "no implicit conversion of #{name} into Integer"
      end
    end
    special = @special
    sign = @sign
    if special == :nan
      return "NaN"
    elsif special == :inf
      return sign < 0 ? "-Infinity" : "#{plus}Infinity"
    end
    head = sign < 0 ? "-" : plus
    coef = @coef
    return "#{head}0.0" if coef == 0
    digits = coef.to_s
    e = exponent
    unless float
      return "#{head}0.#{BigDecimal.__group(digits, group, false)}e#{e}"
    end
    nd = digits.bytesize
    if e <= 0
      int_s = "0"
      frac_s = "0" * -e + digits
    elsif e >= nd
      int_s = digits + "0" * (e - nd)
      frac_s = "0"
    else
      int_s = digits.byteslice(0, e).to_s
      frac_s = digits.byteslice(e, nd - e).to_s
    end
    "#{head}#{BigDecimal.__group(int_s, group, true)}.#{BigDecimal.__group(frac_s, group, false)}"
  end

  # s in groups of n joined by spaces, counted from the right end or the left
  def self.__group(s, n, from_right)
    len = s.bytesize
    return s if n <= 0 || len <= n
    out = ""
    i = 0
    first = from_right ? len % n : n
    first = n if first == 0
    out << s.byteslice(0, first).to_s
    i = first
    while i < len
      out << " "
      out << s.byteslice(i, n).to_s
      i += n
    end
    out
  end

  def inspect
    to_s
  end

  # [sign, digits, 10, exponent]: self = sign * 0.digits * 10**exponent
  def split
    special = @special
    return [0, "NaN", 10, 0] if special == :nan
    return [@sign, "Infinity", 10, 0] if special == :inf
    [@sign, @coef.to_s, 10, exponent]
  end

  # CRuby's words of 9 digits, aligned on the point, times 9
  def __word_prec
    coef = @coef
    return 9 if !@special.nil? || coef == 0
    exp = @exp
    top = @nd + exp - 1
    (top / 9 - exp / 9 + 1) * 9
  end

  def _dump(level = nil)
    "#{__word_prec}:#{to_s}"
  end

  def self._load(str)
    s = str.to_s
    colon = s.index(":")
    s = s.byteslice(colon + 1, s.bytesize - colon - 1).to_s if colon
    __parse(s, true)
  end

  def __check_finite
    special = @special
    return if special.nil?
    if special == :nan
      raise FloatDomainError, "Computation results in 'NaN' (Not a Number)"
    end
    raise FloatDomainError, "Computation results in '#{@sign < 0 ? "-" : ""}Infinity'"
  end

  def to_i
    __check_finite
    exp = @exp
    n = exp >= 0 ? @coef * BigDecimal.__pow10(exp) : @coef / BigDecimal.__pow10(-exp)
    @sign < 0 ? -n : n
  end

  def to_int
    to_i
  end

  def to_f
    special = @special
    if special == :nan
      return Float::NAN
    elsif special == :inf
      return @sign < 0 ? -Float::INFINITY : Float::INFINITY
    end
    # -(0.0), not a -0.0 literal: mrbc's C dump of a gem writes that as
    # "-0", which C reads as the integer 0
    return(@sign < 0 ? -(0.0) : 0.0) if @coef == 0
    to_s.to_f
  end

  def to_r
    __check_finite
    exp = @exp
    n = @sign < 0 ? -@coef : @coef
    return Rational(n * BigDecimal.__pow10(exp), 1) if exp >= 0
    Rational(n, BigDecimal.__pow10(-exp))
  end

  # nil for NaN and for what is not a number
  def <=>(other)
    o = BigDecimal.__operand(other, __coerce_prec)
    return nil if o.nil? || nan? || o.nan?
    a = __cmp_rank
    b = o.__cmp_rank
    return a <=> b if a != b
    return 0 if a == 0 || a.abs == 3
    m = __cmp_abs(o)
    a > 0 ? m : -m
  end

  # -3 -Infinity, -2 negative, 0 zero, 2 positive, 3 Infinity
  def __cmp_rank
    s = sign
    return 0 if s.abs == 1
    s
  end

  # |self| <=> |o|, both finite and nonzero
  def __cmp_abs(o)
    a = exponent
    b = o.exponent
    return a <=> b if a != b
    x = @coef
    y = o.__coef
    nx = @nd
    ny = o.__nd
    if nx < ny
      x *= BigDecimal.__pow10(ny - nx)
    elsif ny < nx
      y *= BigDecimal.__pow10(nx - ny)
    end
    x <=> y
  end

  # <=> for the operators: false for NaN, ArgumentError for what is not a
  # number
  def __compare(other)
    c = self <=> other
    return c unless c.nil?
    return nil if nan? || !BigDecimal.__operand(other, 32).nil?
    name = other.nil? ? "nil" : other.class.to_s
    raise ArgumentError, "comparison of BigDecimal with #{name} failed: coercion was not possible"
  end

  def <(other)
    c = __compare(other)
    !c.nil? && c < 0
  end

  def <=(other)
    c = __compare(other)
    !c.nil? && c <= 0
  end

  def >(other)
    c = __compare(other)
    !c.nil? && c > 0
  end

  def >=(other)
    c = __compare(other)
    !c.nil? && c >= 0
  end

  def ==(other)
    (self <=> other) == 0
  end

  def ===(other)
    self == other
  end

  def eql?(other)
    self == other
  end

  # [other, self] as BigDecimals: Integer and Float operators come here
  def coerce(other)
    [__operand!(other), self]
  end

  def hash
    special = @special
    return [special, @sign].hash unless special.nil?
    coef = @coef
    return 0.hash if coef == 0
    [@sign, coef, @exp].hash
  end
end

module Kernel
  def BigDecimal(value, *prec, exception: true)
    if prec.size > 1
      raise ArgumentError, "wrong number of arguments (given #{prec.size + 1}, expected 1..2)"
    end
    BigDecimal.__convert(value, prec[0])
  rescue ArgumentError, TypeError
    raise if exception
    nil
  end
end

class BigDecimal
  INFINITY = __special(:inf, 1)
  NAN = __special(:nan, 1)
end
