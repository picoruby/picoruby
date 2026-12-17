# Test runner for `rake test:gems:picoruby`. Named, so that it builds under
# build/picoruby-test and leaves build/host (rake picoruby:debug) alone:
# the twin builds this binary with AOT, and a shared build/host handed
# that binary to the next host build and measurement.
MRuby::Build.new('picoruby-test') do |conf|
  conf.toolchain :gcc

  conf.cc.defines << "PICORB_PLATFORM_POSIX"
  conf.cc.defines << "MRB_TICK_UNIT=4"
  conf.cc.defines << "MRB_TIMESLICE_TICK_COUNT=3"
  conf.cc.defines << "PICORB_DEBUG"
  conf.cc.defines << "MRB_INT64"
  conf.cc.defines << "MRB_NO_BOXING"
  conf.cc.defines << "MRB_UTF8_STRING"

  conf.picoruby

  # Link OpenSSL libraries for socket SSL support
  conf.linker.libraries << 'ssl'
  conf.linker.libraries << 'crypto'

  conf.gembox "mruby-posix"
  conf.gembox "minimum"
  conf.gembox "core"
  conf.gembox "stdlib"
  conf.gem core: 'picoruby-bin-picoruby'
  conf.gem core: 'picoruby-picotest'

  # As host-full.rb has it: picoruby-logger is initialized on require, and
  # a file on the load path wins over it (picoruby-require's tests)
  conf.gems["picoruby-logger"].lazy_init = true
  conf.cc.defines << "PICORB_REQUIRE_LOAD_PATH_FIRST"
end
