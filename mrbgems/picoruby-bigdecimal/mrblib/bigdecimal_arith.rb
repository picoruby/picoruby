# Arithmetic, BigDecimal.mode and BigDecimal.limit, with the precision rules
# of CRuby's bigdecimal 4.1: + - * are exact, a quotient keeps
# max(precision of the operands) + 16 digits and 32 at least, and limit,
# when set, rounds what + - * / give.
class BigDecimal
  def self.mode(which, value = nil)
    if which == ROUND_MODE
      @rounding_mode = __mode_of(value) unless value.nil?
      return @rounding_mode
    end
    if value == true
      @exception_mode = @exception_mode | which
    elsif value == false
      @exception_mode = @exception_mode & ~which
    end
    @exception_mode & which
  end

  # a rounding mode: an Integer of ROUND_*, or its name
  def self.__mode_of(value)
    case value
    when ROUND_UP, :up then ROUND_UP
    when ROUND_DOWN, :down, :truncate then ROUND_DOWN
    when ROUND_HALF_UP, :half_up, :default then ROUND_HALF_UP
    when ROUND_HALF_DOWN, :half_down then ROUND_HALF_DOWN
    when ROUND_HALF_EVEN, :half_even, :banker then ROUND_HALF_EVEN
    when ROUND_CEILING, :ceiling, :ceil then ROUND_CEILING
    when ROUND_FLOOR, :floor then ROUND_FLOOR
    else raise ArgumentError, "invalid rounding mode (#{value})"
    end
  end

  def self.limit(n = nil)
    old = @limit
    unless n.nil?
      raise ArgumentError, "argument must be positive" if n < 0
      @limit = n
    end
    old
  end

  def self.double_fig
    16
  end

  def self.save_limit
    old = @limit
    begin
      yield
    ensure
      @limit = old
    end
  end

  def self.save_rounding_mode
    old = @rounding_mode
    begin
      yield
    ensure
      @rounding_mode = old
    end
  end

  def self.save_exception_mode
    old = @exception_mode
    begin
      yield
    ensure
      @exception_mode = old
    end
  end

  # v as a BigDecimal for an operation, a Rational to prec digits; nil
  # when v is none of the numbers
  def self.__operand(v, prec)
    case v
    when BigDecimal then v
    when Integer then __convert(v, nil)
    when Float then __from_float(v, 0)
    when Rational then __from_ratio(v.numerator, v.denominator, prec)
    else nil
    end
  end

  # the digits a Rational operand of self gets
  def __coerce_prec
    w = __word_prec
    w < 32 ? 32 : w
  end

  def __operand!(v)
    o = BigDecimal.__operand(v, __coerce_prec)
    if o.nil?
      name = v.nil? ? "nil" : v.class.to_s
      raise TypeError, "#{name} can't be coerced into BigDecimal"
    end
    o
  end

  # self + o, or self - o with negate, exact
  def __add(o, negate)
    osign = negate ? -o.__sign : o.__sign
    special = @special
    ospecial = o.__special
    if special == :nan || ospecial == :nan
      return BigDecimal.__special(:nan, 1)
    elsif special == :inf
      return BigDecimal.__special(:nan, 1) if ospecial == :inf && osign != @sign
      return BigDecimal.__special(:inf, @sign)
    elsif ospecial == :inf
      return BigDecimal.__special(:inf, osign)
    end
    sign = @sign
    coef = @coef
    exp = @exp
    ocoef = o.__coef
    oexp = o.__exp
    if coef == 0 && ocoef == 0
      return BigDecimal.__make(sign < 0 && osign < 0 ? -1 : 1, 0, 0)
    elsif ocoef == 0
      return self
    elsif coef == 0
      return negate ? BigDecimal.__make(osign, ocoef, oexp, o.__nd) : o
    end
    e = exp < oexp ? exp : oexp
    a = coef * BigDecimal.__pow10(exp - e)
    a = -a if sign < 0
    b = ocoef * BigDecimal.__pow10(oexp - e)
    b = -b if osign < 0
    sum = a + b
    sum < 0 ? BigDecimal.__make(-1, -sum, e) : BigDecimal.__make(1, sum, e)
  end

  # self * o, exact
  def __mul(o)
    sign = @sign * o.__sign
    special = @special
    ospecial = o.__special
    if special == :nan || ospecial == :nan
      return BigDecimal.__special(:nan, 1)
    elsif !special.nil? || !ospecial.nil?
      return BigDecimal.__special(:nan, 1) if zero? || o.zero?
      return BigDecimal.__special(:inf, sign)
    end
    BigDecimal.__make(sign, @coef * o.__coef, @exp + o.__exp)
  end

  # r rounded to BigDecimal.limit digits, when a limit is set
  def __limited(r)
    limit = BigDecimal.__limit
    return r if limit == 0 || !r.finite?
    BigDecimal.__round(r.__sign, r.__coef, r.__exp, limit, BigDecimal.__rounding_mode)
  end

  # r to digits significant digits; 0 leaves it as it is
  def __digits(r, digits)
    return r if digits == 0 || !r.finite?
    BigDecimal.__round(r.__sign, r.__coef, r.__exp, digits, BigDecimal.__rounding_mode)
  end

  def +(other)
    __limited(__add(__operand!(other), false))
  end

  def -(other)
    __limited(__add(__operand!(other), true))
  end

  def *(other)
    __limited(__mul(__operand!(other)))
  end

  def add(other, digits)
    __check_digits(digits)
    return self + other if digits == 0
    __digits(__add(__operand!(other), false), digits)
  end

  def sub(other, digits)
    __check_digits(digits)
    return self - other if digits == 0
    __digits(__add(__operand!(other), true), digits)
  end

  def mult(other, digits)
    __check_digits(digits)
    return self * other if digits == 0
    __digits(__mul(__operand!(other)), digits)
  end

  def __check_digits(digits)
    raise ArgumentError, "negative precision" if digits < 0
  end

  # self / other to digits significant digits; 0: as BigDecimal#/ keeps
  def __div(other, digits)
    o = __operand!(other)
    sign = @sign * o.__sign
    special = @special
    ospecial = o.__special
    if special == :nan || ospecial == :nan
      return BigDecimal.__special(:nan, 1)
    elsif special == :inf
      return BigDecimal.__special(:nan, 1) if ospecial == :inf
      return BigDecimal.__special(:inf, sign)
    elsif ospecial == :inf
      return BigDecimal.__make(sign, 0, 0)
    end
    ocoef = o.__coef
    if ocoef == 0
      return BigDecimal.__special(:nan, 1) if @coef == 0
      if BigDecimal.__exception_mode & EXCEPTION_ZERODIVIDE != 0
        raise FloatDomainError, "Divide by zero"
      end
      return BigDecimal.__special(:inf, sign)
    end
    return BigDecimal.__make(sign, 0, 0) if @coef == 0
    if digits == 0
      a = precision
      b = o.precision
      digits = (a > b ? a : b) + 16
      digits = 32 if digits < 32
      limit = BigDecimal.__limit
      digits = limit if limit > 0 && limit < digits
    end
    BigDecimal.__round_ratio(sign, @coef, ocoef, @exp - o.__exp, digits, BigDecimal.__rounding_mode, @nd, o.__nd)
  end

  def /(other)
    __div(other, 0)
  end

  def quo(other, digits = 0)
    __check_digits(digits)
    __div(other, digits)
  end

  # div(other): the quotient floored to an Integer; div(other, digits): the
  # quotient to that many digits (0: as BigDecimal#/)
  def div(other, digits = nil)
    if digits.nil?
      o = __operand!(other)
      if finite? && o.infinite?
        # floored: 0, or -1 for the other sign
        return zero? || @sign == o.__sign ? 0 : -1
      end
      a, b = __scaled(o)
      return a / b
    end
    __check_digits(digits)
    __div(other, digits)
  end

  # self and o as Integers on a common power of ten, for div and modulo;
  # raises for NaN, the infinities and a zero o
  def __scaled(o)
    __check_finite
    o.__check_finite
    ocoef = o.__coef
    raise ZeroDivisionError, "divided by 0" if ocoef == 0
    exp = @exp
    oexp = o.__exp
    e = exp < oexp ? exp : oexp
    a = @coef * BigDecimal.__pow10(exp - e)
    a = -a if @sign < 0
    b = ocoef * BigDecimal.__pow10(oexp - e)
    b = -b if o.__sign < 0
    [a, b, e]
  end

  def %(other)
    o = __operand!(other)
    special = __mod_special(o)
    unless special.nil?
      return special if special.is_a?(BigDecimal)
      # x % Infinity: x when they have the same sign, Infinity otherwise
      return zero? || @sign == o.__sign ? self : o
    end
    a, b, e = __scaled(o)
    r = a % b
    r < 0 ? BigDecimal.__make(-1, -r, e) : BigDecimal.__make(1, r, e)
  end

  def modulo(other)
    self % other
  end

  # self - other * (self / other).truncate
  def remainder(other)
    o = __operand!(other)
    special = __mod_special(o)
    unless special.nil?
      return special if special.is_a?(BigDecimal)
      return self
    end
    a, b, e = __scaled(o)
    r = a % b
    r -= b if r != 0 && (a < 0) != (b < 0)
    r < 0 ? BigDecimal.__make(-1, -r, e) : BigDecimal.__make(1, r, e)
  end

  def divmod(other)
    [div(other), self % other]
  end

  # for % and remainder: NaN when either is NaN or self is infinite, true
  # when o alone is infinite, nil when both are finite
  def __mod_special(o)
    return BigDecimal.__special(:nan, 1) if nan? || o.nan? || !@special.nil?
    return true unless o.finite?
    nil
  end

  def -@
    special = @special
    return self if special == :nan
    return BigDecimal.__special(:inf, -@sign) unless special.nil?
    BigDecimal.__make(-@sign, @coef, @exp)
  end

  def +@
    self
  end

  def abs
    special = @special
    return self if special == :nan
    return BigDecimal.__special(:inf, 1) unless special.nil?
    BigDecimal.__make(1, @coef, @exp)
  end
end

# Rounding
class BigDecimal
  # self rounded at the n-th digit after the point (before it when n is
  # negative), in mode
  def __round_at(n, mode)
    exp = @exp
    return self if !@special.nil? || exp >= -n
    unit = BigDecimal.__pow10(-n - exp)
    coef = @coef
    q = coef / unit
    r = coef % unit
    q += 1 if BigDecimal.__round_up?(@sign, q, r, unit, mode)
    BigDecimal.__make(@sign, q, -n)
  end

  # round, round(n) with n <= 0: an Integer; round(n) with n > 0, and any
  # round given a mode, positional or half: (:up, :down, :even, nil): a
  # BigDecimal
  def round(*args, **opts)
    if args.size > 2
      raise ArgumentError, "wrong number of arguments (given #{args.size}, expected 0..2)"
    end
    n = args.empty? ? 0 : args[0]
    raise TypeError, "no implicit conversion of nil into Integer" if n.nil?
    integer = args.size < 2 && opts.empty?
    mode =
      if args.size > 1
        BigDecimal.__mode_of(args[1])
      elsif opts.key?(:half)
        half = opts[:half]
        if half.nil?
          BigDecimal.__rounding_mode
        elsif half == :up
          ROUND_HALF_UP
        elsif half == :down
          ROUND_HALF_DOWN
        elsif half == :even
          ROUND_HALF_EVEN
        else
          raise ArgumentError, "invalid rounding mode (#{half})"
        end
      else
        BigDecimal.__rounding_mode
      end
    if integer && n <= 0
      __check_finite
      return __round_at(n, mode).to_i
    end
    return self unless finite?
    # BigDecimal.limit does not apply, as in CRuby
    __round_at(n, mode)
  end

  def floor(n = nil)
    __round_to(n, ROUND_FLOOR)
  end

  def ceil(n = nil)
    __round_to(n, ROUND_CEILING)
  end

  def truncate(n = nil)
    __round_to(n, ROUND_DOWN)
  end

  # floor, ceil and truncate: an Integer with no n, else a BigDecimal
  def __round_to(n, mode)
    if n.nil?
      __check_finite
      return __round_at(0, mode).to_i
    end
    return self unless finite?
    __round_at(n, mode)
  end

  # the integer part
  def fix
    return self unless finite?
    __round_at(0, ROUND_DOWN)
  end

  # the fraction part
  def frac
    return self unless finite?
    exp = @exp
    return BigDecimal.__make(@sign, 0, 0) if exp >= 0
    BigDecimal.__make(@sign, @coef % BigDecimal.__pow10(-exp), exp)
  end
end
