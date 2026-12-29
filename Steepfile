MRUBYC_SIG = "mrbgems/picoruby-mrubyc/sig"

target :mrbgems do
#  stdlib_path(
#    core_root:   MRUBYC_SIG,
#    stdlib_root: "" # Skip loading stdlib RBSs
#  )

  Dir.glob("**/sig/").each do |dir|
    # Exclude vendor/ because gems installed there (e.g. on GHA) have sig/ dirs
    # that cause duplicate RBS declaration errors.
    # build/ holds the RBS the picoruby-aot generator gathers per gem
    # (build/aot-analyze/sig, build/<target>/aot-workspace/sig): copies of
    # these same files. The Spinel submodule carries RBS of its own.
    unless dir.include?("lib/prism") || dir.start_with?("build/") || dir.include?(MRUBYC_SIG) || dir.include?("task-ext") || dir.include?("vendor/") || dir.include?("picoruby-aot/lib/spinel/")
      signature dir
    end
  end

  check "mrblib"
  Dir.glob([
    "**/mrblib/",
    "mrbgems/picoruby-socket/mrblib_io/",
    "mrbgems/picoruby-shell/shell_executables/",
    "**/task/"
  ]).each { |dir| check dir }

  # Skip checking String as #each_char and #each_byte raise error
  ignore "mrbgems/picoruby-picotest/mrblib/picotest/runner.rb"
  ignore "mrbgems/picoruby-mrubyc/lib/mrubyc/mrblib/array.rb"
  ignore "mrbgems/picoruby-mrubyc/lib/mrubyc/mrblib/range.rb"
  ignore "mrbgems/picoruby-mrubyc/lib/mrubyc/mrblib/string.rb"
  ignore "mrbgems/picoruby-task-ext/mrblib/task.rb"
  ignore "mrbgems/picoruby-mruby/lib/mruby"
  ignore "mrblib"
  ignore "build"

  # Task class sig is excluded from signature loading (task-ext)
  ignore "mrbgems/picoruby-shell/shell_executables/taskstat.rb"
  # We need to figure out how to manage shell commands
  ignore "mrbgems/picoruby-shell/shell_executables/sl.rb"
  # R2P2 uses IO.new without arguments (embedded environment)
  ignore "mrbgems/picoruby-r2p2/mrblib/main_task.rb"

  # CRuby's time.rb (time gem 0.5.0) copied as it is; its RBS is in
  # mrbgems/picoruby-date/sig/time.rbs
  ignore "mrbgems/picoruby-date/mrblib/time.rb"

  # mrubyc submodule files that cannot be modified
  ignore "mrbgems/picoruby-mrubyc/lib/mrubyc/mrblib/object.rb"
  ignore "mrbgems/picoruby-mrubyc/lib/mrubyc/mrblib/global.rb"
  ignore "mrbgems/picoruby-mrubyc/lib/mrubyc/mrblib/numeric.rb"
  ignore "mrbgems/picoruby-mrubyc/lib/mrubyc/mrblib/hash.rb"
  ignore "mrbgems/picoruby-mrubyc/lib/mrubyc/mrblib/enum.rb"
end
