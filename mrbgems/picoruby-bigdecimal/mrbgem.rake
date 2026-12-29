MRuby::Gem::Specification.new('picoruby-bigdecimal') do |spec|
  spec.license = 'MIT'
  spec.author  = 'Akira Matsuda'
  spec.summary = 'BigDecimal, as CRuby\'s bigdecimal (mruby VM only)'

  spec.require_name = 'bigdecimal'
  spec.require_features = ['bigdecimal/util']
  mruby_gems = "#{MRUBY_ROOT}/mrbgems/picoruby-mruby/lib/mruby/mrbgems"
  spec.add_dependency 'picoruby-mruby'
  # the coefficient of a BigDecimal is an Integer of any size
  spec.add_dependency 'mruby-bigint', gemdir: "#{mruby_gems}/mruby-bigint"
  # to_r, and BigDecimal(Rational, n)
  spec.add_dependency 'mruby-rational', gemdir: "#{mruby_gems}/mruby-rational"
  # 1 + BigDecimal("0.1"): Integer and Float operators ask BigDecimal#coerce
  spec.add_dependency 'mruby-coerce', gemdir: "#{mruby_gems}/mruby-coerce"
end
