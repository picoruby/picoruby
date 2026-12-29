# BigDecimal#**, #power, #sqrt, BigMath.exp and BigMath.log, from the Ruby
# half of CRuby's bigdecimal 4.1.3 (lib/bigdecimal.rb), with its block
# iterations written as while loops.
#
# Copyright (C) the bigdecimal authors. Ruby's license or BSD-2-Clause:
# https://github.com/ruby/bigdecimal/blob/master/LICENSE
class BigDecimal
  module Internal
    # extra precision for intermediate results, as BigDecimal.double_fig
    EXTRA_PREC = 16

    def self.coerce_to_bigdecimal(x, prec, method_name)
      case x
      when BigDecimal
        return x
      when Integer, Float
        return BigDecimal(x, 0)
      when Rational
        return BigDecimal(x, prec > 32 ? prec : 32)
      end
      raise ArgumentError, "#{x.inspect} can't be coerced into BigDecimal"
    end

    def self.coerce_validate_prec(prec, method_name, accept_zero = false)
      unless prec.is_a?(Integer)
        original = prec
        if prec.respond_to?(:to_int)
          prec = prec.to_int
        else
          raise TypeError, "no implicit conversion of #{original.class} into Integer"
        end
        raise TypeError, "can't convert #{original.class} to Integer" unless prec.is_a?(Integer)
      end
      if accept_zero
        raise ArgumentError, "Negative precision for #{method_name}" if prec < 0
      elsif prec <= 0
        raise ArgumentError, "Zero or negative precision for #{method_name}"
      end
      prec
    end

    def self.infinity_computation_result
      if BigDecimal.mode(BigDecimal::EXCEPTION_ALL) & BigDecimal::EXCEPTION_INFINITY != 0
        raise FloatDomainError, "Computation results in 'Infinity'"
      end
      BigDecimal::INFINITY
    end

    def self.underflow_computation_result
      if BigDecimal.mode(BigDecimal::EXCEPTION_ALL) & BigDecimal::EXCEPTION_UNDERFLOW != 0
        raise FloatDomainError, 'Exponent underflow'
      end
      BigDecimal(0)
    end

    def self.nan_computation_result
      if BigDecimal.mode(BigDecimal::EXCEPTION_ALL) & BigDecimal::EXCEPTION_NaN != 0
        raise FloatDomainError, "Computation results to 'NaN'"
      end
      BigDecimal::NAN
    end

    # Newton's method with the precision growing: yields each precision,
    # the smallest first. A block, as upstream: the callers' steps close
    # over their own variables.
    def self.newton_loop(prec, initial_precision = 8, safe_margin = 2)
      # @type var precs: Array[Integer]
      precs = []
      while prec > initial_precision
        precs << prec
        prec = (prec + 1) / 2 + safe_margin
      end
      i = precs.size - 1
      while i >= 0
        yield precs[i]
        i -= 1
      end
    end

    # Math.log(x.to_f), for an exponent past a Float's too
    def self.float_log(x)
      e = x.exponent
      Math.log(x._decimal_shift(-e).to_f) + e * Math.log(10)
    end

    # f(x) = (x/d0)*(1+(x/d1)*(1+(x/d2)*(1+...))) by binary splitting; ds is
    # 1..ds_size
    def self.taylor_sum_binary_splitting(x, ds_size, prec)
      # @type var fs: Array[[BigDecimal, BigDecimal]]
      fs = []
      i = 1
      while i <= ds_size
        fs << [BigDecimal(0), BigDecimal(i)]
        i += 1
      end
      xn = x
      first = true
      while fs.size > 1
        # (1 + a0/a1 + x/a1 * (1 + b0/b1 + x/b1 * rest)) to
        # (1 + (a0*b1+x*(b0+b1))/(a1*b1) + (x*x)/(a1*b1) * rest)
        xn = xn.mult(xn, prec) unless first
        first = false
        # @type var merged: Array[[BigDecimal, BigDecimal]]
        merged = []
        size = fs.size
        j = 0
        while j < size
          a = fs[j]
          b = fs[j + 1]
          if b.nil?
            e = xn.exponent
            b = [BigDecimal(0), BigDecimal(1)._decimal_shift((e > 0 ? e : 0) + 2)]
          end
          merged << [
            (a[0] * b[1]).add(xn * (b[0] + b[1]), prec),
            a[1].mult(b[1], prec)
          ]
          j += 2
        end
        fs = merged
      end
      BigDecimal(fs[0][0]).div(fs[0][1], prec)
    end
  end

  # self * 10**i, exact
  def _decimal_shift(i)
    return self unless finite?
    BigDecimal.__make(@sign, @coef, @exp + i)
  end

  def **(y)
    case y
    when BigDecimal, Integer, Float, Rational
      power(y)
    when nil
      raise TypeError, 'wrong argument type NilClass'
    else
      x, y = y.coerce(self)
      x**y
    end
  end

  def power(y, prec = 0)
    prec = Internal.coerce_validate_prec(prec, :power, true)
    x = self
    y = Internal.coerce_to_bigdecimal(y, prec != 0 ? prec : n_significant_digits, :power)

    return Internal.nan_computation_result if x.nan? || y.nan?
    return BigDecimal(1) if y.zero?

    if y.infinite?
      if x < 0
        return BigDecimal(0) if x < -1 && y.negative?
        return BigDecimal(0) if x > -1 && y.positive?
        raise Math::DomainError, 'Result undefined for negative base raised to infinite power'
      elsif x < 1
        return y.positive? ? BigDecimal(0) : Internal.infinity_computation_result
      elsif x == 1
        return BigDecimal(1)
      else
        return y.positive? ? Internal.infinity_computation_result : BigDecimal(0)
      end
    end

    if x.infinite? && y < 0
      # +0 or -0
      neg = x < 0 && y.frac.zero? && y % 2 == 1
      return neg ? -BigDecimal(0) : BigDecimal(0)
    end

    if x.zero?
      return BigDecimal(0) if y > 0
      if y.frac.zero? && y % 2 == 1 && x.sign == -1
        return -Internal.infinity_computation_result
      else
        return Internal.infinity_computation_result
      end
    elsif x < 0
      if y.frac.zero?
        if y % 2 == 0
          return (-x).power(y, prec)
        else
          return -(-x).power(y, prec)
        end
      else
        raise Math::DomainError, 'Computation results in complex number'
      end
    elsif x == 1
      return BigDecimal(1)
    end

    limit = BigDecimal.limit
    frac_part = y.frac

    if frac_part.zero? && prec == 0 && limit == 0
      # x ** int, exact
      int_part = y.fix.to_i
      neg = int_part < 0
      int_part = -int_part if neg
      ans = BigDecimal(1)
      n = 1
      xn = x
      while true
        ans *= xn if int_part & n == n
        n <<= 1
        break if n > int_part
        xn *= xn
        # overflow or underflow, before it takes all the memory
        if (xn.exponent.abs - 1) * int_part / n >= 0x7FFFFFFFFFFFFFFF
          r = (xn.exponent > 0) ^ neg ? Internal.infinity_computation_result : BigDecimal(0)
          return int_part.even? || x > 0 ? r : -r
        end
      end
      return neg ? BigDecimal(1) / ans : ans
    end

    if prec != 0
      result_prec = prec
    else
      a = x.n_significant_digits
      b = y.n_significant_digits
      m = a > b ? a : b
      m = 16 if m < 16
      result_prec = m + 16
    end
    result_prec = limit if prec == 0 && limit != 0 && limit < result_prec

    prec2 = result_prec + Internal::EXTRA_PREC

    if y < 0
      inv = x.power(-y, prec2)
      return BigDecimal(0) if inv.infinite?
      return Internal.infinity_computation_result if inv.zero?
      return BigDecimal(1).div(inv, result_prec)
    end

    if frac_part.zero? && y.exponent < Math.log(result_prec) * 5 + 20
      # by squaring, y an integer not too large
      pow_prec = prec2 + y.exponent
      n = 1
      xn = x
      ans = BigDecimal(1)
      int_part = y.fix.to_i
      while true
        ans = ans.mult(xn, pow_prec) if int_part & n == n
        n <<= 1
        break if n > int_part
        xn = xn.mult(xn, pow_prec)
      end
      ans.mult(1, result_prec)
    else
      if x > 1 && x.finite?
        # exp(z, prec) needs prec + max(z.exponent, 0) digits for z > 0:
        # estimate (y * log(x)).exponent
        logx_exponent = x < 2 ? (x - 1).exponent : Math.log10(x.exponent).round
        ylogx_exponent = y.exponent + logx_exponent
        prec2 += ylogx_exponent if ylogx_exponent > 0
      end
      BigMath.exp(BigMath.log(x, prec2).mult(y, prec2), result_prec)
    end
  end

  # the square root, to at least prec digits
  def sqrt(prec)
    prec = Internal.coerce_validate_prec(prec, :sqrt, true)
    return Internal.infinity_computation_result if infinite? == 1

    raise FloatDomainError, 'sqrt of negative value' if self < 0
    raise FloatDomainError, "sqrt of 'NaN'(Not a Number)" if nan?
    return self if zero?

    if prec == 0
      limit = BigDecimal.limit
      prec = n_significant_digits + BigDecimal.double_fig
      prec = limit if limit != 0 && limit < prec
    end

    ex = exponent / 2
    x = _decimal_shift(-2 * ex)
    y = BigDecimal(Math.sqrt(x.to_f), 0)
    Internal.newton_loop(prec + Internal::EXTRA_PREC) do |p|
      y = y.add(x.div(y, p), p).div(2, p)
    end
    y._decimal_shift(ex).mult(1, prec)
  end
end

# BigMath.log and BigMath.exp; bigdecimal/math's others are not here.
# Singleton methods, with private instance ones, rather than
# module_function: picoruby-aot compiles a def after module_function as an
# instance method only.
module BigMath
  def self.log(x, prec)
    prec = BigDecimal::Internal.coerce_validate_prec(prec, :log)
    if Object.const_defined?(:Complex) && x.is_a?(Complex)
      raise Math::DomainError, 'Complex argument for BigMath.log'
    end

    x = BigDecimal::Internal.coerce_to_bigdecimal(x, prec, :log)
    return BigDecimal::Internal.nan_computation_result if x.nan?
    raise Math::DomainError, 'Negative argument for log' if x < 0
    return -BigDecimal::Internal.infinity_computation_result if x.zero?
    return BigDecimal::Internal.infinity_computation_result if x.infinite?
    return BigDecimal(0) if x == 1

    prec2 = prec + BigDecimal::Internal::EXTRA_PREC

    # x near 1: log(x) = log(x / exp(logx_approx)) + logx_approx
    if x > 1.01 || x < 0.99
      logx_approx = BigDecimal(BigDecimal::Internal.float_log(x), 0)
      x = x.div(exp(logx_approx, prec2), prec2)
    else
      logx_approx = BigDecimal(0)
    end

    # exp(y) - x = 0 by Newton's method: y -= (exp(y) - x) / exp(y)
    y = BigDecimal(BigDecimal::Internal.float_log(x), 0)
    e = -(x - 1).exponent
    exp_additional_prec = e > 0 ? e : 0
    BigDecimal::Internal.newton_loop(prec2) do |p|
      expy = exp(y, p + exp_additional_prec)
      y = y.sub(expy.sub(x, p).div(expy, p), p)
    end
    y.add(logx_approx, prec)
  end

  # exp(x) by the Taylor series, x small
  def self.__exp_binary_splitting(x, prec)
    return BigDecimal(1) if x.zero?
    # the smallest k with x**k / k! < 10**(-prec): log(k!) - k * log(x) >
    # prec * log(10)
    log10 = Math.log(10)
    logx = BigDecimal::Internal.float_log(x.abs)
    goal = prec * log10
    k = 1
    log_fact = 0.0
    while true
      log_fact += Math.log(k)
      break if log_fact - k * logx > goal
      k += 1
    end
    # exp(x)-1 = x*(1+x/2*(1+x/3*(1+x/4*(1+...))))
    BigDecimal(1) + BigDecimal::Internal.taylor_sum_binary_splitting(x, k, prec)
  end

  def self.exp(x, prec)
    prec = BigDecimal::Internal.coerce_validate_prec(prec, :exp)
    x = BigDecimal::Internal.coerce_to_bigdecimal(x, prec, :exp)
    return BigDecimal::Internal.nan_computation_result if x.nan?
    if x.infinite? || x.exponent >= 21
      if x.positive?
        return BigDecimal::Internal.infinity_computation_result
      elsif x.infinite?
        # exp(-Infinity) is +0, not an underflow
        return BigDecimal(0)
      else
        return BigDecimal::Internal.underflow_computation_result
      end
    end

    return BigDecimal(1) if x.zero?

    # exp(x * 10**cnt) = exp(x)**(10**cnt)
    cnt = x < -1 || x > 1 ? x.exponent : 0
    prec2 = prec + BigDecimal::Internal::EXTRA_PREC + cnt
    x = x._decimal_shift(-cnt)

    # exp(x.xx) * exp(0.00xx) * exp(0.0000xxxx) * ...
    x = x.mult(1, prec2)
    n = 2
    y = BigDecimal(1)
    BigDecimal.save_limit do
      BigDecimal.limit(0)
      while x != 0
        partial_x = x.truncate(n)
        x -= partial_x
        y = y.mult(__exp_binary_splitting(partial_x, prec2), prec2)
        n *= 2
      end
    end

    # exp(x * 10**k) = exp(x * 10**(k - 1)) ** 10
    i = 0
    while i < cnt
      y2 = y.mult(y, prec2)
      y5 = y2.mult(y2, prec2).mult(y, prec2)
      y = y5.mult(y5, prec2)
      i += 1
    end

    y.mult(1, prec)
  end

  private

  def log(x, prec)
    BigMath.log(x, prec)
  end

  def exp(x, prec)
    BigMath.exp(x, prec)
  end
end
