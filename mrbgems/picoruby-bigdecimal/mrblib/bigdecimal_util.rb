# bigdecimal/util, as CRuby's: to_d on the numbers, String and nil. On the
# mruby VM a gem's code is loaded at start, so these are there without the
# require.
class Integer
  def to_d
    BigDecimal(self)
  end
end

class Float
  def to_d(precision = 0)
    BigDecimal(self, precision)
  end
end

class String
  def to_d
    BigDecimal.interpret_loosely(self)
  end
end

class Rational
  def to_d(precision = 0)
    BigDecimal(self, precision)
  end
end

class NilClass
  def to_d
    BigDecimal(0)
  end
end

class BigDecimal
  # "1234.5": the digits, not the exponent form
  def to_digits
    return to_s if nan? || infinite? || zero?
    _, f, _, z = frac.split
    "#{to_i}.#{"0" * -z}#{f}"
  end

  def to_d
    self
  end
end
