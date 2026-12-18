# The `mrbc`, `femtoruby`, `picoruby` and `default` (host) configs all use
# the default build name "host", so they share `build/host`. Switching
# between them (or between debug/prod of the same config) leaves stale
# objects behind: a gem that compiles in a file task of its own (cc.run) is
# not compiled again when the defines change. Record the last host build
# here, by the task that made it (host/prod, picoruby/debug, ...), and clean
# build/host when the marker names another build or there is none (a build
# without a task, an interrupted one, a fresh checkout). Repeated identical
# builds skip the clean and stay fast. Any of these configs cleans
# build/host, so the one about to build does it.
HOST_BUILD_MARKER = "#{MRUBY_ROOT}/build/.last_host_build".freeze

def build_host(name, config, debug:)
  id = "#{name}/#{debug ? 'debug' : 'prod'}"
  prev = (File.read(HOST_BUILD_MARKER).strip if File.exist?(HOST_BUILD_MARKER))
  if prev != id
    puts "==> host build changed (#{prev || 'no record'} -> #{id}); cleaning build/host first"
    sh "MRUBY_CONFIG=#{config} rake clean"
  end
  # The child builds the mode the marker records: PICORB_DEBUG of the
  # caller's environment, of any value, would make a prod build a debug one
  # (lib/picoruby/build.rb reads it), so a prod child runs without it.
  sh({ "MRUBY_CONFIG" => config, "PICORB_DEBUG" => (debug ? "1" : nil) }, "rake")
  mkdir_p File.dirname(HOST_BUILD_MARKER)
  File.write(HOST_BUILD_MARKER, id)
end

def clean_host(config)
  sh "MRUBY_CONFIG=#{config} rake clean"
  rm_f HOST_BUILD_MARKER
end

namespace :mrbc do
  desc "create mrbc debug build"
  task :debug do
    build_host("mrbc", "mrbc", debug: true)
  end

  desc "create mrbc production build"
  task :prod do
    build_host("mrbc", "mrbc", debug: false)
  end
end

namespace :femtoruby do
  desc "create production build"
  task :prod do
    build_host("femtoruby", "femtoruby", debug: false)
  end

  desc "create debug build"
  task :debug do
    build_host("femtoruby", "femtoruby", debug: true)
  end

  desc "clean build files"
  task :clean do
    clean_host("femtoruby")
  end
end

namespace :picoruby do
  desc "create production build (build_config/picoruby.rb)"
  task :prod do
    build_host("picoruby", "picoruby", debug: false)
  end

  desc "create debug build (build_config/picoruby.rb)"
  task :debug do
    build_host("picoruby", "picoruby", debug: true)
  end

  desc "clean build files"
  task :clean do
    clean_host("picoruby")
  end
end

namespace :host do
  desc "create production build (build_config/default.rb, as `rake` does)"
  task :prod do
    build_host("host", "default", debug: false)
  end

  desc "create debug build (build_config/default.rb)"
  task :debug do
    build_host("host", "default", debug: true)
  end

  desc "clean build files"
  task :clean do
    clean_host("default")
  end
end
