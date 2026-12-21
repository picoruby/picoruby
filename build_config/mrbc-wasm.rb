MRuby::CrossBuild.new("mrbc-wasm") do |conf|
  # Generate package.json from template with version from version.h
  conf.generate_package_json_from_template(
    "#{MRUBY_ROOT}/mrbgems/picoruby-wasm/npm/mrbc/package.json.template",
    "#{MRUBY_ROOT}/mrbgems/picoruby-wasm/npm/mrbc/package.json"
  )

  toolchain :clang

  conf.set_build_info

  conf.cc.defines << 'PICORB_PLATFORM_WASM'
  conf.cc.defines << "PICORB_PLATFORM_POSIX"
  # mrbc keeps a 64-bit mrb_int (and thus mrc_int) like the host picorbc, so
  # every target receives the same irep shape. The picoruby-wasm VM runs
  # MRB_INT32 with mruby-bigint and loads an IREP_TT_INT64 literal as a
  # Bignum when it does not fit. Without these mrbconf.h would pick
  # MRB_INT32 on wasm32.
  conf.cc.defines << "MRB_32BIT"
  conf.cc.defines << "MRB_INT64"
  conf.cc.defines << "MRB_NO_BOXING"

  conf.cc.command = 'emcc'
  conf.linker.command = 'emcc'
  conf.archiver.command = 'emar'

  # Emscripten flags for Node.js execution
  conf.linker.flags << '-sWASM=1'
  conf.linker.flags << '-sNODERAWFS=1'
  conf.linker.flags << '-sALLOW_MEMORY_GROWTH=1'
  # The default is 64 KB. callMain() copies every argument onto the stack,
  # and the parser is recursive (one level of an expression takes 2 KB), so
  # a few hundred input files with long paths overflowed it. 8 MB is the
  # usual main-thread stack of a native mrbc.
  conf.linker.flags << '-sSTACK_SIZE=8MB'
  conf.linker.flags << '-sEXPORTED_RUNTIME_METHODS=["callMain"]'
  conf.linker.flags << '-sEXIT_RUNTIME=1'
  conf.linker.flags << '-sEXECUTABLE=1'

  # Set executable extension to .js (generates both .js and .wasm)
  conf.exts.executable = '.js'

  # Compiler gems
  conf.gem core: "mruby-compiler"
  conf.gem core: "mruby-bin-mrbc"

  # Set output binary name
  conf.instance_variable_set :@mrbcfile, "bin/mrbc.wasm"
  conf.disable_libmruby
end
