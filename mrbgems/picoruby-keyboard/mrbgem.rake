MRuby::Gem::Specification.new('picoruby-keyboard') do |spec|
  spec.license = 'MIT'
  spec.author  = 'HASUMI Hitoshi'
  spec.summary = 'Layer switching functionality for keyboard matrix'

  if build.picoruby?
    spec.add_dependency 'mruby-toplevel-ext', gemdir: "#{MRUBY_ROOT}/mrbgems/picoruby-mruby/lib/mruby/mrbgems/mruby-toplevel-ext"
  elsif build.femtoruby?
    spec.add_dependency 'picoruby-metaprog'
  end
  spec.add_dependency 'picoruby-usb-hid'
  spec.add_dependency 'picoruby-keyboard_matrix'

  # Key resolution through the layers runs on every event: compiled with
  # picoruby-aot (60 of 68 defs). The tests in test/ are the twin's guard.
  spec.aot = true
  spec.aot_include_widened = true
  # These call the block given to start for each key event: it sends the
  # report and does not wait.
  spec.aot_procs_do_not_wait = %w[
    Keyboard#handle_mt_key Keyboard#handle_lt_key Keyboard#activate_modifier
    Keyboard#deactivate_modifier Keyboard#flush_buffered_key
  ]
end
