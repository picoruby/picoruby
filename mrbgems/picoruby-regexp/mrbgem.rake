MRuby::Gem::Specification.new('picoruby-regexp') do |spec|
  spec.license = 'MIT'
  spec.author  = 'HASUMI Hitoshi'
  spec.summary = 'Regular expressions on a Pike VM engine'

  spec.require_name = 'regexp'

  # both gems define Regexp and MatchData
  spec.add_conflict 'picoruby-regexp_light'

  # String#slice! keeps the VM's own forms under another name, so
  # mruby-string-ext must define slice! before this gem's init runs
  if build.picoruby?
    spec.add_dependency 'mruby-string-ext', gemdir: "#{MRUBY_ROOT}/mrbgems/picoruby-mruby/lib/mruby/mrbgems/mruby-string-ext"
  end

  # sub and gsub with a block or a Hash, and scan with a block, run these
  # Ruby loops on their own frame (exec_ruby_loop() in src/mruby/regexp.c).
  # Thus, the block runs with no C frame between it and the task. A loop
  # that picoruby-aot compiles to C puts the C frame back, so keep the
  # loops in the irep.
  spec.aot_exclude = %w[String#__sub_loop String#__scan_loop]

  # lib/regex_engine.c and regex_engine.h are the engine. It needs only
  # regex_malloc, regex_realloc and regex_free, which src/*/regexp.c
  # supplies over the VM allocator.
  spec.cc.include_paths << "#{dir}/lib"

  engine = "#{dir}/lib/regex_engine.c"
  obj = "#{build_dir}/src/#{objfile('regex_engine')}"
  file obj => engine do |t|
    spec.cc.run t.name, t.prerequisites[0]
  end
  spec.objs << obj
end
