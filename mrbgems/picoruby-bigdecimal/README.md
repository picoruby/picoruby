# picoruby-bigdecimal

`BigDecimal` and `Kernel#BigDecimal`, as CRuby's bigdecimal 4.1, written in
Ruby over Integer, for the mruby VM. The host build (`build_config/default.rb`)
builds it.

```ruby
conf.gem core: "picoruby-bigdecimal"
```

```ruby
BigDecimal("0.1") + BigDecimal("0.2")    #=> 0.3e0
BigDecimal("1") / 3                      #=> 0.33333333333333333333333333333333e0
BigDecimal("1.2345").round(2)            #=> 0.123e1
BigDecimal("-1234567.891").to_s("3F")    #=> "-1 234 567.891"
1 + BigDecimal("0.5")                    #=> 0.15e1
"1.5".to_d                               #=> 0.15e1
BigDecimal("2").sqrt(20)                 #=> 0.14142135623730950488e1
BigMath.log(BigDecimal("10"), 20)        #=> 0.2302585092994045684e1
```

A finite value is a sign, an Integer coefficient and a power of ten; NaN
and the infinities are values too. The precision rules are CRuby's: `+`,
`-` and `*` are exact, a quotient keeps the precision of its larger operand
plus 16 digits (32 at least), `div`, `quo`, `add`, `sub` and `mult` take a
number of digits, and `BigDecimal.limit` and the rounding and exception
modes of `BigDecimal.mode` apply as there.

## Differences from CRuby

- `BigDecimal.mode` and `BigDecimal.limit` are the same for every thread
  and task; CRuby keeps them per thread.
- `bigdecimal/util` (`to_d` on Integer, Float, String, Rational and nil) is
  there from the start: the mruby VM loads a gem's code when the program
  starts, and `require "bigdecimal/util"` only marks it loaded.
- Of `BigMath`, only `exp` and `log` are here; `bigdecimal/math`
  (`BigMath.PI`, `BigMath.sin` and the rest) is not provided.
- `1 == BigDecimal("1")` is false and `Rational(1, 2) + BigDecimal("1")`
  raises TypeError: mruby's `Integer#==` and `Float#==` do not ask an
  operand of another class, and Rational's operators do not call `coerce`.
  `BigDecimal("1") == 1` is true.
- A shift by more than about 250,000 digits (an operation between, or a
  rounding of, values that far apart, such as `BigDecimal("1e300000") + 1`)
  raises RangeError: mruby-bigint computes no power of ten past 1,000,000
  bits.
- `BigDecimal(float, 13)` and `BigDecimal(float, 14)` can differ from
  CRuby's in the last digit: CRuby rounds there in double arithmetic.
- It is slower than CRuby's, which is in C, most on long numbers (tens of
  thousands of digits).

`**`, `power`, `sqrt`, `BigMath.exp` and `BigMath.log`
(`mrblib/bigdecimal_power.rb`) come from the Ruby half of CRuby's
bigdecimal 4.1.3, under Ruby's license or the BSD-2-Clause license.
