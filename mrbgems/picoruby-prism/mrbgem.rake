MRuby::Gem::Specification.new('picoruby-prism') do |spec|
  spec.license = 'MIT'
  spec.author  = 'HASUMI Hitoshi'
  spec.summary = 'The Prism Ruby API over the Prism of mruby-compiler'

  # The parser is the one mruby-compiler compiles, built with its
  # serialization API: the build defines MRC_PRISM_SERIALIZATION.
  spec.add_dependency 'mruby-compiler', core: 'mruby-compiler'
  # Prism.dump_options packs the options (Array#pack)
  spec.add_dependency 'mruby-pack', gemdir: "#{MRUBY_ROOT}/mrbgems/picoruby-mruby/lib/mruby/mrbgems/mruby-pack"

  compiler_dir = "#{MRUBY_ROOT}/mrbgems/mruby-compiler"
  spec.cc.include_paths << "#{build.build_root}/prism/include"
  spec.cc.include_paths << "#{compiler_dir}/vendor/prism/include"
end
