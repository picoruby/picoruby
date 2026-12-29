# The expected values are CRuby's (bigdecimal 4.1.3)
class BigDecimalMathTest < Picotest::Test
  def bd(*a)
    BigDecimal(*a)
  end

  def test_integer_powers
    assert_equal("[0.1024e4, 0.125e0, 0.121e1, 0.1e1, 0.1e1, Infinity, -0.8e1, 0.1e-19, 0.377834343329e2, 0.4e1]",
      [bd("2")**10, bd("2")**-3, bd("1.1")**2, bd("2")**0, bd("0")**0, bd("0")**-1, bd("-2")**3, bd("10")**-20, (bd("1.01")**365).round(10), 2**bd("2")].inspect)
  end

  def test_fractional_powers_and_roots
    assert_equal("[0.14142135623730950488016887242097e1, 0.14142135623730950488016887242097e1, 0.2e1, 0.1414213562e1, 0.3333333333e0]",
      [bd("2")**0.5, bd("2")**bd("0.5"), bd("4")**Rational(1,2), bd("2").power(0.5, 10), bd("3").power(-1, 10)].inspect)
    assert_raise(Math::DomainError) { bd("-2")**0.5 }
    assert_equal("[NaN, Infinity, 0.0]", [bd("NaN")**2, bd("Infinity")**2, bd("Infinity")**-1].inspect)
    assert_equal("[0.14142135623730950488e1, 0.2e1, 0.0, 0.1414213562373095e1]", [bd("2").sqrt(20), bd("4").sqrt(10), bd("0").sqrt(5), bd("2").sqrt(0)].inspect)
    assert_raise(FloatDomainError) { bd("-1").sqrt(10) }
  end

  def test_exp_log
    assert_equal("[0.27182818284590452354e1, 0.2302585092994045684e1, 0.2718281828e1, 0.6931471806e0, -Infinity]",
      [BigMath.exp(bd("1"), 20), BigMath.log(bd("10"), 20), BigMath.exp(1, 10), BigMath.log(bd("2"), 10), BigMath.log(bd("0"), 10)].inspect)
    assert_raise(Math::DomainError) { BigMath.log(bd("-1"), 10) }
    assert_equal("[0.15e3, 0.15e-1]", [bd("1.5")._decimal_shift(2), bd("1.5")._decimal_shift(-2)].inspect)
  end

  def test_more_values
    assert_equal("[0.3678794411714423216e0, 0.268337286520874e6, 0.230258509299405e3, -0.690775527898214e1, 0.1267650600228229401496703205376e31, 0.275567596063e1, 0.111111110605555554405416661434e5, 0.1414213562e-1, Infinity]",
      [BigMath.exp(bd("-1"),20), BigMath.exp(bd("12.5"),15), BigMath.log(bd("1e100"),15), BigMath.log(bd("0.001"),15), bd("2").power(100, 0), bd("1.5").power(bd("2.5"), 12), bd("123456789").sqrt(30), bd("0.0002").sqrt(10), bd("Infinity").sqrt(5)].inspect)
    assert_raise(TypeError) { bd("2")**nil }
    assert_raise(ArgumentError) { bd("2").sqrt(-1) }
    assert_raise(ArgumentError) { BigMath.exp(1, 0) }
  end
end
