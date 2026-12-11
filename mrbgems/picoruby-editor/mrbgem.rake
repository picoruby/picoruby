MRuby::Gem::Specification.new('picoruby-editor') do |spec|
  spec.license = 'MIT'
  spec.author  = 'HASUMI Hitoshi'
  spec.summary = 'Library for editor-like application'

  if build.posix?
    if build.femtoruby?
      spec.add_dependency('picoruby-posix-io')
    elsif build.picoruby?
      spec.add_dependency('mruby-io')
    end
  else
    spec.add_dependency 'picoruby-littlefs'
    spec.add_dependency 'picoruby-vfs'
  end
  if build.picoruby?
    spec.add_dependency 'mruby-string-ext', gemdir: "#{MRUBY_ROOT}/mrbgems/picoruby-mruby/lib/mruby/mrbgems/mruby-string-ext"
  end
  spec.add_dependency 'picoruby-env'
  spec.add_dependency 'picoruby-io-console'

  # Every keystroke redraws through the UTF-8 width helpers: compiled with
  # picoruby-aot they run about 9x faster on a pico2.
  spec.aot = true
  spec.aot_include_widened = true
  # These call the blocks given to refresh_footer and refresh_cursor: they
  # draw the footer and place the cursor, and do not wait.
  spec.aot_procs_do_not_wait = %w[
    Editor::Screen#refresh Editor::Screen#refresh_cursor_and_footer
    Editor::Screen#refresh_footer_only Editor::Screen#refresh_current_line
  ]
end

