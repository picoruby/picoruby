MRuby::Gem::Specification.new('picoruby-prism') do |spec|
  spec.license = 'MIT'
  spec.author  = 'HASUMI Hitoshi'
  spec.summary = 'The Prism Ruby API over the Prism of mruby-compiler'

  # The C side is for the mruby VM only (mrb_* API)
  spec.add_dependency 'picoruby-mruby'
  # The parser is the one mruby-compiler compiles, built with its
  # serialization API (MRC_PRISM_SERIALIZATION). mruby-compiler reads the
  # define when its own mrbgem.rake runs, so the define here reaches it
  # only in a build config that names this gem first, as the test configs
  # of test:gems do. Any other config defines it itself (default.rb).
  build.cc.defines << 'MRC_PRISM_SERIALIZATION' unless build.cc.has_define?('MRC_PRISM_SERIALIZATION')
  spec.add_dependency 'mruby-compiler', core: 'mruby-compiler'
  # Prism.dump_options packs the options (Array#pack)
  spec.add_dependency 'mruby-pack', gemdir: "#{MRUBY_ROOT}/mrbgems/picoruby-mruby/lib/mruby/mrbgems/mruby-pack"

  compiler_dir = "#{MRUBY_ROOT}/mrbgems/mruby-compiler"
  spec.cc.include_paths << "#{build.build_root}/prism/include"
  spec.cc.include_paths << "#{compiler_dir}/vendor/prism/include"
end
