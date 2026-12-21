MRuby::Gem::Specification.new('picoruby-date') do |spec|
  spec.license = ['MIT', 'BSD-2-Clause'] # BSD-2-Clause: mrblib/time.rb, from the time gem
  spec.author  = 'Akira Matsuda'
  spec.summary = 'Date and DateTime, as CRuby\'s date (mruby VM only)'

  spec.require_name = 'date'
  # Rational (fractions of a day and of a second) is a gem of the mruby VM
  spec.add_dependency 'picoruby-mruby'
  spec.add_dependency 'mruby-rational', gemdir: "#{MRUBY_ROOT}/mrbgems/picoruby-mruby/lib/mruby/mrbgems/mruby-rational"
  # A fraction of a day to the nanosecond, and the cross products of two,
  # are past mrb_int
  spec.add_dependency 'mruby-bigint', gemdir: "#{MRUBY_ROOT}/mrbgems/picoruby-mruby/lib/mruby/mrbgems/mruby-bigint"
  # Time, and Time::Strftime, which formats a Date too
  spec.add_dependency 'picoruby-time'
  # Date._parse
  spec.add_dependency 'picoruby-regexp'
end
