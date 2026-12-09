# The expected values are CRuby's (bigdecimal 4.1.3)
class BigDecimalTest < Picotest::Test
  def bd(*a, **k)
    BigDecimal(*a, **k)
  end

  def test_strings
    assert_equal("[0.123e1, -0.0, 0.10005e4, 0.12e2, 0.1e-2, 0.1e4, 0.5e0, 0.5e1, NaN, -Infinity, 0.1e3]",
      ["1.23","-0","+1_000.5"," 12 ","1e-3","1E+3",".5","5.","NaN","-Infinity","1d2"].map { |s| bd(s) }.inspect)
    bad = ["1x","1__0","_1","","e1","1e","- 1","0x1A","Inf"]
    bad.each { |s| assert_raise(ArgumentError) { bd(s) } }
    assert_equal("0.1e1", bd("1_").inspect)
    assert_nil(bd("1x", exception: false))
    assert_nil(bd(nil, exception: false))
    # a String ignores the precision
    assert_equal("0.123456e1", bd("1.23456", 3).inspect)
  end

  def test_integers_and_rationals
    assert_equal("[0.1234567890123456789e20, -0.7e1, 0.0]", [bd(1234567890 * 10**10 + 1234567890), bd(-7), bd(0)].inspect)
    assert_equal("[0.33333e0, 0.7e0]", [bd(Rational(1,3),5), bd(Rational(2,3),1)].inspect)
    assert_raise(ArgumentError) { bd(Rational(1,3)) }
    assert_raise(ArgumentError) { bd("1", -1) }
  end

  def test_floats
    assert_equal("[0.1e0, 0.3333333333333333e0, 0.123e1, -0.0, 0.1e21, 0.15e-6, 0.3e0, 0.1180591620717411e22, 0.1234567891234567e9, 0.5e-323]",
      [bd(0.1), bd(1.0/3), bd(1.23456,3), bd(-0.0), bd(1e20), bd(1.5e-7), bd(0.1+0.2), bd(2.0**70), bd(123456789.123456789), bd(5e-324)].inspect)
    # half-even on the shortest digits, not on the binary value
    assert_equal("[0.2e0, 0.2e0, 0.4e0, 0.4e0, 0.268e1, 0.27e1, 0.12e1, 0.1e1, 0.12e0, 0.1e2, 0.2e1, 0.5e0, 0.15e1]",
      [bd(0.15,1), bd(0.25,1), bd(0.35,1), bd(0.45,1), bd(2.675,3), bd(2.675,2), bd(1.15,2), bd(1.005,3), bd(0.125,2), bd(9.95,2), bd(2.5,1), bd(0.5,1), bd(1.5,0)].inspect)
    assert_raise(ArgumentError) { bd(0.1, 17) }
    assert_equal("NaN", bd(Float::NAN).inspect)
  end

  def test_bad_types_and_identity
    assert_raise(TypeError) { bd(nil) }
    assert_raise(TypeError) { bd(Object.new) }
    assert_raise(TypeError) { bd(:a) }
    x = bd("1.5")
    assert_true(bd(x).equal?(x))
    assert_true(x.frozen?)
    assert_raise(NoMethodError) { BigDecimal.new("1") }
    assert_raise(TypeError) { BigDecimal.allocate }
  end

  def test_loosely
    assert_equal("[0.15e1, 0.2e1, 0.0, 0.10005e4, 0.1e6]",
      ["1.5abc"," 2x","abc","1_000.5","1e5z"].map { |s| BigDecimal.interpret_loosely(s) }.inspect)
  end

  def test_readers
    x = bd("-1.5")
    assert_equal([-2, true, false, false, true, false, nil], [x.sign, x.negative?, x.positive?, x.zero?, x.finite?, x.nan?, x.infinite?])
    assert_equal("-0.15e1", x.nonzero?.inspect)
    assert_equal([1, -1, 2, -2, 0, 3, -3], %w[0 -0 1 -1 NaN Infinity -Infinity].map { |s| bd(s).sign })
    assert_equal([1, -1], [bd("Infinity").infinite?, bd("-Infinity").infinite?])
    assert_equal([0, 1, 2, -1, 3, 0], %w[0 1 10 0.01 123.45 -0.5].map { |s| bd(s).exponent })
    assert_equal([[0,0,0],[1,0,1],[2,0,1],[2,2,1],[5,2,5],[11,0,1],[2,1,2],[3,3,2]],
      %w[0 1 10 0.01 123.45 1e10 1.200 12e-3].map { |s| y = bd(s); [y.precision, y.scale, y.n_significant_digits] })
    assert_equal([5, 2], bd("123.45").precision_scale)
  end

  def test_to_s_formats
    x = bd("-1234567.891")
    assert_equal(["-0.1234567891e7", "-1234567.891", "-1 234 567.891", "-0.12345 67891e7", "-1234567.891", "-0.123 456 789 1e7", "-0.1234567891e7"],
      [x.to_s, x.to_s("F"), x.to_s("3F"), x.to_s("+5E"), x.to_s(" F"), x.to_s(3), x.to_s("E")])
    assert_equal(["0.12e-3", "0.00012", "10000000000.0", "-0.0", "0.0", "+1.0", "100.0", "0.12 34 56e-3"],
      [bd("0.00012").to_s, bd("0.00012").to_s("F"), bd("1e10").to_s("F"), bd("-0").to_s("F"), bd("0").to_s, bd("1").to_s("+F"), bd("100").to_s("F"), bd("0.000123456").to_s("2E")])
    assert_equal(["12 34.56 78", "-0.12 34 56 78e4", "0.1234 5678 9e5", "-0.0", "+Infinity", "+0.5e0", "0.1e1"],
      [bd("1234.5678").to_s("2F"), bd("-1234.5678").to_s(" 2E"), bd("12345.6789").to_s("4E"), bd("-0").to_s("+F"), bd("Infinity").to_s("+F"), bd("0.5").to_s("+"), bd("1").to_s(1)])
    assert_equal(["NaN", "NaN", "Infinity", "-Infinity"], [bd("NaN").to_s, bd("NaN").to_s("F"), bd("Infinity").to_s("F"), bd("-Infinity").to_s])
    assert_raise(ArgumentError) { bd("1").to_s(0) }
    assert_raise(TypeError) { bd("1").to_s(nil) }
  end

  def test_split_and_dump
    assert_equal([[-1, "125", 10, 2], [1, "0", 10, 0], [0, "NaN", 10, 0], [1, "1", 10, -2]],
      [bd("-12.5").split, bd("0").split, bd("NaN").split, bd("1e-3").split])
    assert_equal(["18:0.15e1", "36:0.123456789012345678901e20", "9:NaN", "9:0.1e-19", "9:0.123456789e9", "18:0.123456789e10", "9:0.0"],
      [bd("1.5")._dump, bd("12345678901234567890.1")._dump, bd("NaN")._dump, bd("1e-20")._dump, bd("123456789")._dump, bd("1234567890")._dump, bd("0")._dump])
    assert_equal("[0.15e1, -0.0, Infinity]", [BigDecimal._load("18:0.15e1"), BigDecimal._load("1:-0.0"), BigDecimal._load("9:Infinity")].inspect)
  end

  def test_conversions
    assert_equal([-1, 1000000 * 10**14, 1], [bd("-1.9").to_i, bd("1e20").to_i, bd("1.9").to_int])
    assert_raise(FloatDomainError) { bd("NaN").to_i }
    assert_raise(FloatDomainError) { bd("Infinity").to_i }
    f = [bd("0.1").to_f, bd("1e400").to_f, bd("1e-400").to_f, bd("-0").to_f, bd("-1e-400").to_f]
    assert_equal("[0.1, Infinity, 0.0, -0.0, -0.0]", f.inspect)
    assert_true(bd("NaN").to_f.nan?)
    assert_equal([Rational(-5, 4), Rational(1000, 1)], [bd("-1.25").to_r, bd("1e3").to_r])
  end

  def test_add_sub_mul_exact
    assert_equal("[0.3e0, 0.10000000000000000000000000000000000000001e21, -0.2e1, -0.3375e1, 0.11e1, 0.133333333333333333333333333333333e1]",
      [bd("0.1")+bd("0.2"), bd("1e20")+bd("1e-20"), bd("1")-3, bd("1.5")*bd("-2.25"), bd("1")+0.1, bd("1")+Rational(1,3)].inspect)
    assert_equal("[0.4115226299999999999999999999999958847737e0, 0.33333333333333333333333333333333000000000000000001e0]",
      [bd("1.23456789")*Rational(1,3), bd("1e-50")+Rational(1,3)].inspect)
  end

  def test_division_precision
    assert_equal("[0.33333333333333333333333333333333e0, 0.66666666666666666666666666666667e0, 0.14285714285714285714285714285714e0, 0.17636684144620811271604928571428571428571e24, 0.33333333333333333333333333333333333333322222222222222222e0, 0.25e1, 0.9765625e-3]",
      [bd("1")/3, bd("2")/3, bd("1")/7, bd("1234567890123456789012345")/7, bd("1")/bd("3.000000000000000000000000000000000000001"), bd("10")/4, bd("1")/1024].inspect)
    assert_equal("0.66666666666666666666666666666666e0",
      BigDecimal.save_rounding_mode { BigDecimal.mode(BigDecimal::ROUND_MODE, :down); bd("2")/3 }.inspect)
    assert_equal("0.300000000000000000000000000000003e1", (bd("1")/Rational(1,3)).inspect)
  end

  def test_sum_of_quotients
    s = bd("0")
    i = 1
    while i <= 300
      s += bd("1") / i
      i += 1
    end
    assert_equal("0.62826638802995034619194855410472838e1", s.inspect)
  end

  def test_quo_div_and_digit_forms
    assert_equal("[0.33333333333333333333333333333333e0, 0.33333e0, 0.66667e0, 0.66666666666666666666666666666667e0, 3, -4, 0.3e1]",
      [bd("1").quo(3), bd("1").quo(3, 5), bd("2").div(3, 5), bd("2").div(3, 0), bd("7").div(2), bd("-7").div(2), bd("1").div(Rational(1,3), 5)].inspect)
    assert_equal("[0.223e1, 0.23e0, 0.37e1, 0.22345e1]", [bd("1.2345").add(1,3), bd("1.2345").sub(1,2), bd("1.2345").mult(3,2), bd("1.2345").add(1,0)].inspect)
    assert_raise(ArgumentError) { bd("1").quo(3, -1) }
  end

  def test_modulo
    assert_equal("[0.1e1, 0.2e1, -0.2e1, -0.1e1, [3, 0.15e1], [-4, 0.5e0], 0.0]",
      [bd("7")%3, bd("-7")%3, bd("7").modulo(-3), bd("-7").remainder(3), bd("7.5").divmod(2), bd("-7.5").divmod(2), bd("7.5")%2.5].inspect)
    assert_raise(ZeroDivisionError) { bd("1") % 0 }
    assert_raise(ZeroDivisionError) { bd("1").divmod(0) }
    assert_raise(ZeroDivisionError) { bd("1").div(0) }
  end

  def test_signs_and_specials
    assert_equal("[0.15e1, -0.15e1, -0.0, 0.1e1, 0.0, -0.0, 0.0, -0.0]",
      [bd("-1.5").abs, -bd("1.5"), -bd("0"), +bd("1"), bd("-0")+bd("0"), bd("-0")*1, -bd("-0"), bd("-1")*0].inspect)
    i = bd("Infinity")
    n = bd("NaN")
    assert_equal("[Infinity, NaN, NaN, -Infinity, NaN, 0.0, NaN, Infinity, -Infinity, NaN]",
      [i+1, i-i, i*0, i*-2, n+1, bd("1")/i, i/i, bd("1")/0, bd("-1")/0, bd("0")/0].inspect)
  end

  def test_limit_and_modes
    assert_equal("[0.223e1, 0.37e1, 0.333e0, 0.12345e1, 0.12346e9]",
      BigDecimal.save_limit { BigDecimal.limit(3); r = [bd("1.2345")+1, bd("1.2345")*3, bd("1")/3, bd("1.2345")]; BigDecimal.limit(5); r << bd("123456789")*1 }.inspect)
    assert_equal("0.19e1", BigDecimal.save_limit { BigDecimal.save_rounding_mode { BigDecimal.limit(2); BigDecimal.mode(BigDecimal::ROUND_MODE, :down); bd("1.99")+0 } }.inspect)
    o = BigDecimal.limit(5)
    assert_equal([0, 5], [o, BigDecimal.limit(o)])
    assert_equal([3, 0, 0, 0, 16], [BigDecimal.mode(BigDecimal::ROUND_MODE), BigDecimal.mode(BigDecimal::EXCEPTION_ALL), BigDecimal.mode(BigDecimal::EXCEPTION_NaN), BigDecimal.mode(99), BigDecimal.double_fig])
    assert_equal([1, 7, 5, 2, 4, 3], BigDecimal.save_rounding_mode { %i[up banker ceil truncate half_down default].map { |m| BigDecimal.mode(BigDecimal::ROUND_MODE, m) } })
    assert_raise(ArgumentError) { BigDecimal.mode(BigDecimal::ROUND_MODE, :nope) }
    assert_raise(FloatDomainError) { BigDecimal.save_exception_mode { BigDecimal.mode(BigDecimal::EXCEPTION_ZERODIVIDE, true); bd("1")/0 } }
    assert_raise(FloatDomainError) { BigDecimal.save_exception_mode { BigDecimal.mode(BigDecimal::EXCEPTION_INFINITY, true); bd("Infinity")+1 } }
    assert_raise(FloatDomainError) { BigDecimal.save_exception_mode { BigDecimal.mode(BigDecimal::EXCEPTION_NaN, true); bd("NaN") } }
    assert_equal(3, BigDecimal.mode(BigDecimal::ROUND_MODE))
  end

  def test_round
    assert_equal("[3, -3, 3, 0.123e1, 1200, 0.12e1, 0.14e1, 0.12e1, 0.2e1, 0.3e1, 0.3e1]",
      [bd("2.5").round, bd("-2.5").round, bd("2.5").round(0), bd("1.2345").round(2), bd("1234").round(-2), bd("1.25").round(1, :half_even), bd("1.35").round(1, BigDecimal::ROUND_HALF_EVEN), bd("1.25").round(1, half: :down), bd("2.5").round(half: :even), bd("2.5").round(half: :up), bd("2.5").round(half: nil)].inspect)
    assert_equal("[[0.13e1, -0.13e1], [0.12e1, -0.12e1], [0.12e1, -0.13e1], [0.12e1, -0.12e1], [0.12e1, -0.12e1], [0.13e1, -0.12e1], [0.12e1, -0.13e1]]",
      %i[up down half_up half_down half_even ceiling floor].map { |m| [bd("1.21").round(1, m), bd("-1.25").round(1, m)] }.inspect)
    assert_equal([Integer, Integer, BigDecimal, Integer, 30], [bd("2.5").round.class, bd("2.5").round(0).class, bd("2.5").round(1).class, bd("2.5").round(-1).class, bd("25").round(-1)])
    assert_raise(ArgumentError) { bd("1").round(1, :nope) }
    assert_raise(ArgumentError) { bd("1").round(half: :x) }
    assert_raise(FloatDomainError) { bd("NaN").round }
    # a mode, positional or half:, makes it a BigDecimal
    assert_equal("[0.3e1, 0.1e2, 0.3e1, 0.0, NaN]",
      [bd("2.5").round(0, :up), bd("2.5").round(-1, :up), bd("2.5").round(0, half: :up), bd("2.5").round(-1, half: :even), bd("NaN").round(half: :up)].inspect)
    assert_raise(FloatDomainError) { bd("NaN").round(0) }
    assert_equal("NaN", bd("NaN").round(1).inspect)
    assert_equal("0.123e1", BigDecimal.save_limit { BigDecimal.limit(3); bd("1.2345").round(2) }.inspect)
    assert_equal("[2, 0.12e0]", BigDecimal.save_rounding_mode { BigDecimal.mode(BigDecimal::ROUND_MODE, :half_even); [bd("2.5").round, bd("0.125").round(2)] }.inspect)
  end

  def test_floor_ceil_truncate_fix_frac
    x = bd("-1.25")
    assert_equal("[-2, -1, -1, -0.13e1, -0.12e1, -0.12e1, -0.1e1, -0.25e0, 0.0, 0.12e2, 0.75e0, Infinity, NaN]",
      [x.floor, x.ceil, x.truncate, x.floor(1), x.ceil(1), x.truncate(1), x.fix, x.frac, bd("1.99").floor(-1), bd("12.75").fix, bd("12.75").frac, bd("Infinity").fix, bd("NaN").frac].inspect)
    assert_raise(FloatDomainError) { bd("Infinity").floor }
    assert_equal("[0, 10, -10, 0.1e-1, -0.1e-1, 0.1e6, 0.0, Infinity, -0.1e2, 0.0, -0.0]",
      [bd("0.5").round(-1), bd("5").round(-1), bd("-5").round(-1), bd("0.0001").round(2, :up), bd("-0.0001").round(2, :floor), bd("12.34").round(-5, :up), bd("0.004").round(2), bd("Infinity").round(1), bd("-1.25").floor(-1), bd("0").round(2), bd("-0.001").round(2)].inspect)
  end

  def test_compare
    x = bd("1.5")
    assert_equal([1, -1, 0, true, true, true, nil, nil], [x <=> 1, x <=> 2.0, x <=> Rational(3,2), x > 1, x < 2.0, x == 1.5, x <=> "1", x <=> nil])
    assert_raise(ArgumentError) { bd("1") < nil }
    assert_raise(ArgumentError) { bd("1") < "2" }
    assert_raise(ArgumentError) { bd("1") < Object.new }
    n = bd("NaN")
    assert_equal([nil, false, false, false, nil, false], [n <=> 1, n == n, n < 1, n > 1, bd("1") <=> n, n == 1])
    i = bd("Infinity")
    assert_equal([true, 0, true, true, true, -1, true], [i > 10**100, i <=> Float::INFINITY, -i < -1e308, i == Float::INFINITY, bd("1e30") > 10**29, bd("1") <=> 1e400, bd("1") < 1e400])
    assert_true(bd("1") == 1)
    assert_true(bd("1").eql?(1))
    assert_true(bd("1").eql?(1.0))
    assert_false(bd("1") == Object.new)
  end

  def test_wrong_operands
    assert_raise(TypeError) { bd("1") + nil }
    assert_raise(TypeError) { bd("1") * "2" }
    assert_raise(TypeError) { bd("1") + Object.new }
    assert_raise(TypeError) { bd("1").coerce("2") }
    assert_raise(TypeError) { bd("1").coerce(nil) }
  end

  def test_coerce_and_numeric_operators
    x = bd("1.5")
    assert_equal("[[0.1e1, 0.15e1], [0.25e1, 0.15e1], [0.25e0, 0.15e1]]", [x.coerce(1), x.coerce(2.5), x.coerce(Rational(1,4))].inspect)
    y = bd("0.1")
    assert_equal("[0.11e1, 0.9e0, 0.2e0, 0.1e2, false, 0.15e0, true, 0.1e1, 0.10000000000000000000000000000005e31]",
      [1+y, 1-y, 2*y, 1/y, 1<y, 1.5*y, 1.5>y, 3%bd("2"), (10**30)+bd("0.5")].inspect)
  end

  def test_util
    assert_equal("[0.1e1, 0.1e21, 0.1e0, 0.3333333333333333e0, 0.33333e0, 0.15e1, 0.2e1, 0.0, 0.1e4, 0.0, 0.33333e0, 0.1e1, 0.33333333333333333333333333333333e0]",
      [1.to_d, (10**20).to_d, 0.1.to_d, (1.0/3).to_d, (1.0/3).to_d(5), "1.5abc".to_d, " 2".to_d, "x".to_d, "1_000".to_d, nil.to_d, Rational(1,3).to_d(5), bd("1").to_d, Rational(1,3).to_d].inspect)
    assert_raise(ArgumentError) { 0.1.to_d(17) }
    assert_equal(["1234.5", "0.001", "1.5"], [bd("1234.5").to_digits, bd("-0.001").to_digits, 1.5.to_d.to_digits])
    loaded = begin
      require "bigdecimal/util"
      true
    rescue LoadError
      false
    end
    assert_true(loaded)
  end

  # 15 and 16 digits: the binary value rounded half to even, as dtoa
  def test_floats_to_15_and_16_digits
    # a Float cut short (word boxing on a 32-bit target) has no such digits
    return skip("Float has less than 53 bits") unless BigDecimal::FLOAT_EXACT
    assert_equal("[0.9899299999999999e2, 0.8417100000000001e2, 0.6991774314615729e1, 0.510386930896013e3, 0.1e0, 0.3333333333333333e0, 0.2675e1, -0.9899299999999999e2]",
      [bd(98.993,16), bd(84.171,16), bd(6.9917743146157285,16), bd(510.3869308960135,15), bd(0.1,16), bd(1.0/3,16), bd(2.675,15), bd(-98.993,16)].inspect)
  end

  def test_round_ignores_limit
    assert_equal("[0.12346e3, 0.12346e3, 0.12346e3]",
      BigDecimal.save_limit { BigDecimal.limit(3); x = bd("123.456"); [x.round(2), x.round(2, :up), x.round(2, half: :even)] }.inspect)
  end

  def test_modulo_with_nan_and_infinity
    i = bd("Infinity")
    n = bd("NaN")
    seven = bd("7")
    assert_equal("[NaN, NaN, NaN, 0.7e1, Infinity, -Infinity, -0.7e1, 0.0, 0.7e1, NaN, 0.7e1, -0.7e1, NaN, [0, 0.7e1], [-1, Infinity], 0, -1, 0]",
      [n % 7, seven % n, i % 7, seven % i, bd("-7") % i, seven % -i, bd("-7") % -i, bd("0") % i, seven % Float::INFINITY,
       n.remainder(7), seven.remainder(i), bd("-7").remainder(i), i.remainder(7),
       seven.divmod(i), bd("-7").divmod(i), seven.div(i), bd("-7").div(i), bd("0").div(i)].inspect)
    assert_raise(FloatDomainError) { n.divmod(7) }
    assert_raise(FloatDomainError) { i.divmod(7) }
    assert_raise(FloatDomainError) { seven.div(n) }
  end

  def test_many_trailing_zeros
    assert_equal([50001, 50001, 100001],
      [bd("1" + "0" * 50000).exponent, bd(10**50000).exponent, (bd("1e100000") + 0).exponent])
  end

  def test_equality_and_hash
    assert_true(bd("1.0") == bd("1.00"))
    assert_true(bd("1.0").hash == bd("1").hash)
    assert_true(bd("1").eql?(bd("1.0")))
    assert_equal(:a, { bd("1") => :a }[bd("1.00")])
    n = bd("NaN")
    assert_false(n == n)
    assert_false(n.eql?(n))
  end
end
