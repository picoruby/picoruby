require 'tempfile'
require_relative "#{MRUBY_ROOT}/mrbgems/picoruby-picotest/mrblib/picotest.rb"

desc "shorthand for test:gems:steep"
task :steep => "test:gems:steep"

desc "shorthand for test:all"
task :test => "test:all"

namespace :test do

  # TEST_TASK lets a gem add test-only dependencies. Set it for a test run
  # only. Every rake process loads this file, and a child rake started with
  # sh inherits ENV. When this line ran unconditionally, the test
  # dependencies leaked into device builds: picoruby-vfs pulled
  # picoruby-mruby into the R2P2 FemtoRuby build, which then failed.
  if Rake.application.top_level_tasks.any? { |t| t == "test" || t == "steep" || t.start_with?("test:") }
    ENV['TEST_TASK'] = "yes"
  end

  desc "run all tests"
  task :all => ["gems:steep", "gems:picoruby", "gems:host", "gems:femtoruby", "gems:wasm"]

  task :build_femtoruby_test do
    puts "Building test runner with femtoruby-test.rb..."
    sh "PICORB_DEBUG=yes MRUBY_CONFIG=femtoruby-test rake clean"
    sh "PICORB_DEBUG=yes MRUBY_CONFIG=femtoruby-test rake all"
  end

  task :build_picoruby_test do
    puts "Building test runner with picoruby-test.rb..."
    sh "PICORB_DEBUG=yes MRUBY_CONFIG=picoruby-test rake clean"
    sh "PICORB_DEBUG=yes MRUBY_CONFIG=picoruby-test rake all"
  end

  task :build_wasm_test do
    puts "Building test runner with picoruby-wasm-test.rb..."
    sh "MRUBY_CONFIG=picoruby-wasm-test rake clean"
    sh "MRUBY_CONFIG=picoruby-wasm-test rake all"
  end

  namespace :gems do
    desc "steep check"
    task :steep do
      sh "bundle exec steep check --log-level=fatal"
    end

    desc "run test for a gem on FemtoRuby"
    task :femtoruby, [:specified_gem] do |t, args|
      unless run_test_for_gems('femtoruby', specified_gems(args))
        exit 1
      end
    end

    desc "run test for a gem on PicoRuby"
    task :picoruby, [:specified_gem] do |t, args|
      unless run_test_for_gems('picoruby', specified_gems(args))
        exit 1
      end
    end

    desc "run test for a gem on the host build (build_config/default.rb, without picoruby-vfs)"
    task :host, [:specified_gem] do |t, args|
      unless run_test_for_gems('host', specified_gems(args))
        exit 1
      end
    end

    desc "run test for a gem on WASM (Node.js runtime)"
    task :wasm, [:specified_gem] do |t, args|
      unless run_test_for_gems('wasm', specified_gems(args))
        exit 1
      end
    end

    desc "run test for a gem on PicoRuby built as 32-bit (-m32, MRB_INT32 + word boxing)"
    task :picoruby32, [:specified_gem] do |t, args|
      unless run_test_for_gems('picoruby32', specified_gems(args))
        exit 1
      end
    end

    desc "AOT twin: the picotest of the gems on the irep build, the AOT build and the AOT build with widened defs must give the same summary"
    task :aot_twin, [:specified_gem] do |t, args|
      # No argument: every gem test:gems:picoruby runs.
      unless run_aot_twin(specified_gems(args))
        exit 1
      end
    end

    desc "AOT twin on the 32-bit host build (MRB_INT32, word boxing, mruby-bigint): where a Bignum shows"
    task :aot_twin32, [:specified_gem] do |t, args|
      unless run_aot_twin(specified_gems(args), 'picoruby32')
        exit 1
      end
    end

    desc "AOT twin on the wasm build (the gems test:gems:wasm runs, under the Node runner)"
    task :aot_twin_wasm, [:specified_gem] do |t, args|
      unless run_aot_twin(specified_gems(args), 'wasm')
        exit 1
      end
    end

  end
end

# The gems a test task was given, as one comma-separated string, or nil
# for all. Rake splits `rake "test:gems:picoruby[a,b]"` on the commas into
# the named argument and the extras; `[a b]` is accepted as well.
def specified_gems(args)
  list = ([args[:specified_gem]] + args.extras).compact.flat_map { |s| s.split(/[\s,]+/) }
  list.empty? ? nil : list.join(",")
end

# The AOT twin. The same picotest suite runs three times, each on a fresh
# build of the host test binary: the irep (the baseline), the AOT build
# (PICORB_AOT=1) and the AOT build that also compiles the defs Spinel
# widened (PICORB_AOT_WIDENED=1). The per-class and total summary lines of
# the three runs must match: a compiled method that behaves differently
# from its irep shows up as a changed count. The logs land under
# build/aot-twin/<variant>.log (build/aot-twin32/ for the 32-bit host
# build, vm_type 'picoruby32'; build/aot-twin-wasm/ for the wasm build,
# vm_type 'wasm').
def run_aot_twin(gems, vm_type = 'picoruby')
  variants = {
    "irep" => { "PICORB_AOT" => nil, "PICORB_AOT_WIDENED" => nil },
    "aot" => { "PICORB_AOT" => "1", "PICORB_AOT_WIDENED" => nil },
    "widened" => { "PICORB_AOT" => "1", "PICORB_AOT_WIDENED" => "1" },
  }
  suffix = { 'picoruby' => '', 'picoruby32' => '32', 'wasm' => '-wasm' }.fetch(vm_type)
  log_dir = "#{MRUBY_ROOT}/build/aot-twin#{suffix}"
  FileUtils.mkdir_p(log_dir)
  summaries = {}
  compiled = {}
  variants.each do |name, env|
    log = "#{log_dir}/#{name}.log"
    puts "==> aot twin: #{name} on #{vm_type} (#{gems || 'all gems'})"
    target = gems ? "\"test:gems:#{vm_type}[#{gems}]\"" : "test:gems:#{vm_type}"
    system(env, "bash", "-o", "pipefail", "-c",
           "rake #{target} 2>&1 | tee #{log}")
    text = File.read(log).gsub(/\e\[[0-9;]*m/, "")
    lines = []
    klass = nil
    text.each_line do |l|
      l = l.rstrip
      if l =~ /\A(\w+Test):\z/
        klass = $1
      elsif l =~ /\A\s*success: \d+, failure: \d+/ && klass
        lines << "#{klass}: #{l.strip}"
        klass = nil
      elsif l =~ /\ATotal: /
        lines << l
      end
    end
    summaries[name] = lines
    compiled[name] = text.scan(/^aot-gen: .*$/)
  end

  puts
  puts "==> aot twin: result"
  compiled["aot"].each { |l| puts "  typed:   #{l.sub('aot-gen: ', '')}" }
  compiled["widened"].each { |l| puts "  widened: #{l.sub('aot-gen: ', '')}" }
  base = summaries["irep"]
  ok = !base.empty?
  puts "  irep summary missing (the baseline did not run)" unless ok
  %w[aot widened].each do |name|
    if summaries[name] == base
      puts "  #{name}: SAME as irep (#{base.size} summary lines)"
    else
      ok = false
      puts "  #{name}: DIFF from irep"
      (base | summaries[name]).each do |l|
        a = base.include?(l) ? "irep" : "    "
        b = summaries[name].include?(l) ? name : " " * name.size
        puts "    [#{a}|#{b}] #{l}" unless base.include?(l) && summaries[name].include?(l)
      end
    end
  end
  puts "  logs: #{log_dir}/{irep,aot,widened}.log"
  ok
end

def run_test_for_gems(vm_type, specified_gem)
  gems = collect_gems(vm_type, specified_gem)
  if gems.empty?
    puts "No gems found for testing."
    return false
  end

  if vm_type == 'wasm'
    # WASM uses Node.js runner
    wasm_runner = File.expand_path("#{MRUBY_ROOT}/mrbgems/picoruby-wasm/tools/wasm-runner.mjs")
    ENV['PICORB_TEST_TARGET_VM'] = "node #{wasm_runner}"
  elsif vm_type == 'picoruby32'
    # A cross build of the host (picoruby32-test.rb) lands under its own name
    ENV['PICORB_TEST_TARGET_VM'] = File.expand_path("./build/picoruby32-test/bin/picoruby")
  elsif vm_type == 'host'
    # default.rb renamed to host-test (create_temp_build_config)
    ENV['PICORB_TEST_TARGET_VM'] = File.expand_path("./build/host-test/bin/picoruby")
  else
    # The test configs are named builds (picoruby-test.rb, femtoruby-test.rb)
    # and land under their own names, apart from build/host.
    ENV['PICORB_TEST_TARGET_VM'] = File.expand_path("./build/#{vm_type}-test/bin/#{vm_type}")
  end

  puts "Strategy: Full build for"
  gems.each { |gem| puts "  - #{gem[:name]}" }
  config_path = create_temp_build_config("#{vm_type}-test.rb", gems, vm_type)
  puts "Building test binary on #{vm_type}..."
  # PICORB_TEST_BINARY marks the build of the test binary itself, for a
  # gem whose mrbgem.rake needs that binary's gem set (picoruby-vfs orders
  # itself after mruby-dir and mruby-io). TEST_TASK cannot serve: it is set
  # in every process of a test run, the gem collection included.
  # The host binary is built without TEST_TASK: under it a gem adds its
  # test-only dependencies (picoruby-sqlite3 adds picoruby-vfs), and the
  # binary would no longer be the host build.
  env_prefix = vm_type == 'host' ? "env -u TEST_TASK " : ""
  unless ENV['SKIP_BUILD']
    sh "#{env_prefix}PICORB_DEBUG=1 PICORB_TEST_BINARY=1 MRUBY_CONFIG=#{config_path} rake clean"
    sh "#{env_prefix}PICORB_DEBUG=1 PICORB_TEST_BINARY=1 MRUBY_CONFIG=#{config_path} rake all"
  end
  failed = {}
  gems.each do |gem|
    runner = run_picotest_runner(gem, [])
    failed[gem[:name]] = runner if runner
  rescue => e
    failed[gem[:name]] = e
  end
  print_failed_gems(failed) unless failed.empty?
  return failed.empty?
ensure
  File.unlink(config_path) if config_path && File.exist?(config_path)
end

# Repeat the failures at the bottom: a gem's own summary is far above, with
# the output of the gems after it in between. failed: gem name => its runner,
# or the exception that stopped it.
def print_failed_gems(failed)
  puts "#{Picotest::RED}Some tests failed:#{Picotest::RESET}"
  failed.each do |name, cause|
    puts
    puts "#{Picotest::RED}#{name}#{Picotest::RESET}"
    if cause.is_a?(Picotest::Runner)
      cause.print_errors
    else
      puts "#{Picotest::RED}  #{cause.class}: #{cause.message}#{Picotest::RESET}"
    end
  end
end

def collect_gems(vm_type, specified_gem = nil)
  vm = case vm_type
       when 'femtoruby' then 'mrubyc'
       when 'wasm' then 'mruby'  # WASM uses mruby VM
       else 'mruby'
       end
  build = create_test_collection_build(vm_type)
  gems_dir = File.expand_path("#{MRUBY_ROOT}/mrbgems/")
  gems = []
  Dir.glob(["#{gems_dir}/picoruby-*", "#{gems_dir}/mruby-*", "#{gems_dir}/picoruby-aot/fixtures/picoruby-*"]).map do |gem_path|
    next unless Dir.exist?("#{gem_path}/test")
    # Upstream mruby gems vendored as git submodules (e.g. mruby-compiler)
    # are used as-is; their test/ directories hold mrbtest-style tests, not
    # picotest ones. PicoRuby's own gems that live in submodules (e.g.
    # picoruby-funicular) ship picotest tests and must still be collected.
    next if File.exist?("#{gem_path}/.git") && !File.basename(gem_path).start_with?('picoruby-')
    # One gem, or several separated by commas (one build carries them all)
    next if specified_gem && !specified_gem.split(",").include?(File.basename(gem_path))
    if Dir.exist?("#{gem_path}/src/#{vm}")
      # C extension exists for the target VM
      name = File.basename(gem_path)
    elsif !Dir.exist?("#{gem_path}/src/mruby") && !Dir.exist?("#{gem_path}/src/mrubyc")
      # Only pure Ruby implementation
      name = File.basename(gem_path)
    else
      next
    end
    dir = File.dirname(gem_path) == gems_dir ? nil : gem_path
    spec = load_test_gem_spec(build, name, dir)
    next unless spec
    next unless gem_supported_for_test_target?(spec, vm_type)
    test_rbfiles = collect_test_rbfiles(spec, gem_path, vm_type)
    next if test_rbfiles.empty?
    gems << {name: name, require_name: spec.require_name, test_rbfiles: test_rbfiles, spec: spec, dir: dir}
  end
  resolve_gem_conflicts_for_test_target(build, gems, vm_type, specified_gem)
end

def create_test_collection_build(vm_type)
  build_name = "#{vm_type}-test-collection"
  build_dir = "#{MRUBY_ROOT}/build/test-collection"
  build = if vm_type == 'wasm'
    MRuby::CrossBuild.new(build_name, build_dir) do |conf|
      configure_test_collection_build(conf, vm_type)
    end
  else
    MRuby::Build.new(build_name, build_dir, internal: true) do |conf|
      configure_test_collection_build(conf, vm_type)
    end
  end
  build
end

def configure_test_collection_build(conf, vm_type)
  conf.disable_libmruby
  conf.cc.defines << "PICORB_PLATFORM_POSIX"
  if vm_type == 'femtoruby'
    conf.cc.defines << "PICORB_VM_MRUBYC"
    # Real FemtoRuby builds define PICORB_INT64, which lib/picoruby/build.rb
    # (the #femtoruby helper) translates to MRBC_INT64 (64-bit mrbc_int_t).
    # This build does not go through that helper, so define MRBC_INT64
    # directly to keep the test VM's integer width in sync with production.
    # Without it, mrbc_int_t defaults to 32-bit and microsecond timestamps
    # (e.g. UART#last_read_timestamp_us) overflow to negative after ~35 min uptime.
    conf.cc.defines << "PICORB_INT64"
    conf.cc.defines << "MRBC_INT64"
  else
    conf.cc.defines << "PICORB_VM_MRUBY"
  end
  if vm_type == 'wasm'
    conf.cc.defines << "PICORB_PLATFORM_WASM"
    conf.cc.command = 'emcc'
  end
end

def load_test_gem_spec(build, name, dir = nil)
  return build.gems[name] if build.gems[name]

  spec = build.gem(dir ? { gemdir: dir } : { core: name })
  spec&.setup
  spec
rescue => e
  warn "WARNING: Failed to load #{name} for test discovery: #{e.class}: #{e.message}"
  nil
end

def resolve_gem_conflicts_for_test_target(build, gems, vm_type, specified_gem)
  target_specs = test_target_base_gem_names(vm_type).filter_map { |name| load_test_gem_spec(build, name) }
  protected_names = protected_test_gem_names(build, gems, vm_type)
  rejected = {}

  gems.each do |gem|
    next if protected_names.include?(gem[:name])
    next unless conflicts_with_any_name?(gem[:spec], protected_names) ||
                conflicts_with_any_spec?(gem[:spec], target_specs) ||
                target_specs.any? { |target_spec| conflict_declared?(target_spec, gem[:spec]) }

    rejected[gem[:name]] = true
  end

  loop do
    removed = false
    gems.each do |gem|
      next if rejected[gem[:name]]

      gems.each do |other|
        next if gem[:name] == other[:name] || rejected[other[:name]]
        next unless conflict_declared?(gem[:spec], other[:spec])

        rejected[conflict_loser(gem[:name], other[:name], specified_gem)] = true
        removed = true
      end
    end
    break unless removed
  end

  gems.reject { |gem| rejected[gem[:name]] }
end

def protected_test_gem_names(build, gems, vm_type)
  names = test_target_base_gem_names(vm_type)
  gems.each do |gem|
    names.concat(dependency_gem_names(build, gem[:spec]))
  end
  names.uniq
end

def dependency_gem_names(build, spec, seen = {})
  return [] if seen[spec.name]
  seen[spec.name] = true

  spec.dependencies.flat_map do |dependency|
    dependency_spec = load_dependency_spec(build, dependency)
    [dependency[:gem], *(dependency_spec ? dependency_gem_names(build, dependency_spec, seen) : [])]
  end
end

def test_target_base_gem_names(vm_type)
  case vm_type
  when 'femtoruby'
    ['picoruby-mrubyc']
  when 'wasm'
    ['picoruby-wasm']
  else
    []
  end
end

def conflicts_with_any_name?(spec, names)
  spec.conflicts.any? { |conflict| names.include?(conflict[:gem]) }
end

def conflicts_with_any_spec?(spec, other_specs)
  other_specs.any? { |other_spec| conflict_declared?(spec, other_spec) }
end

def conflict_declared?(spec, other_spec)
  spec.conflicts.any? { |conflict| conflict[:gem] == other_spec.name }
end

def conflict_loser(name, other_name, specified_gem)
  specified = specified_gem ? specified_gem.split(",") : []
  return other_name if specified.include?(name)
  return name if specified.include?(other_name)

  other_name
end

def wasm_build_config_gem_names
  @wasm_build_config_gem_names ||= begin
    config_path = File.expand_path("#{MRUBY_ROOT}/build_config/picoruby-wasm.rb")
    # The build_config appends -debug to the target name under PICORB_DEBUG.
    target_name = "picoruby-wasm#{ENV['PICORB_DEBUG'] ? '-debug' : ''}"
    # Evaluating the production WASM build config gives the exact set of gems
    # (gemboxes and transitive dependencies expanded) that end up in the WASM
    # binary. Stub package.json generation so this discovery step does not
    # touch the working tree, and drop the temporary target afterwards.
    MRuby.targets.delete(target_name)
    MRuby::Build.class_eval do
      alias_method :__test_orig_generate_package_json, :generate_package_json_from_template
      def generate_package_json_from_template(*); end
    end
    begin
      load config_path
      build = MRuby.targets[target_name]
      if build
        # After loading the config, build.gems only holds the gems named
        # directly (explicit conf.gem lines plus gembox contents), and their
        # specs are not set up yet, so their dependency lists are still empty.
        # List#setup runs the per-gem setup and dependency resolution to a fixed
        # point, growing build.gems to the full transitive closure that ships in
        # the WASM binary.
        build.gems.setup(build)
        build.gems.map(&:name)
      else
        []
      end
    ensure
      MRuby::Build.class_eval do
        alias_method :generate_package_json_from_template, :__test_orig_generate_package_json
        remove_method :__test_orig_generate_package_json
      end
      MRuby.targets.delete(target_name)
    end
  end
end

# The gems of build_config/default.rb, transitive dependencies included.
# The config declares the build "host", which the config this rake process
# loaded may have declared already, so a copy under another name is
# evaluated. Without TEST_TASK, as the host binary is built.
def host_build_config_gem_names
  @host_build_config_gem_names ||= begin
    config_path = File.expand_path("#{MRUBY_ROOT}/build_config/default.rb")
    target_name = "host-test-collection"
    content = host_config_renamed(File.read(config_path), target_name)
    saved_test_task = ENV.delete('TEST_TASK')
    MRuby.targets.delete(target_name)
    begin
      eval(content, TOPLEVEL_BINDING, config_path)
      build = MRuby.targets[target_name]
      if build
        build.gems.setup(build)
        build.gems.map(&:name)
      else
        []
      end
    ensure
      ENV['TEST_TASK'] = saved_test_task if saved_test_task
      MRuby.targets.delete(target_name)
    end
  end
end

# default.rb with its build "host" named name instead
def host_config_renamed(content, name)
  renamed = content.sub(/^MRuby::Build\.new do \|conf\|$/, "MRuby::Build.new('#{name}') do |conf|")
  raise "build_config/default.rb: no `MRuby::Build.new do |conf|` line to rename" if renamed == content
  renamed
end

def gem_supported_for_test_target?(spec, vm_type)
  return false if vm_type != 'wasm' && depends_on_gem?(spec.build, spec, 'picoruby-wasm')
  return false if vm_type == 'femtoruby' && depends_on_gem?(spec.build, spec, 'picoruby-mruby')
  return false if vm_type == 'femtoruby' && conflicts_with_gem?(spec.build, spec, 'picoruby-mrubyc')
  # The mruby builds carry mruby-data (stdlib.gembox); a gem that conflicts
  # with it (picoruby-data, the Data of mruby/c) is tested on femtoruby.
  return false if vm_type != 'femtoruby' && conflicts_with_gem?(spec.build, spec, 'mruby-data')
  return false if vm_type == 'wasm' && depends_on_gem?(spec.build, spec, 'picoruby-socket')
  # The socket POSIX port links OpenSSL, which the 32-bit test build has no
  # library for (libssl-dev:i386 is rarely installed).
  return false if vm_type == 'picoruby32' && depends_on_gem?(spec.build, spec, 'picoruby-socket')
  # Only test gems that actually ship in the production WASM binary. The set is
  # derived from build_config/picoruby-wasm.rb (its gemboxes and transitive
  # dependencies included), so hardware gems (uart, gpio, ...) that never build
  # for WASM are skipped instead of being compiled into one big emcc binary.
  return false if vm_type == 'wasm' && !wasm_build_config_gem_names.include?(spec.name)
  # host tests the gems of build_config/default.rb as that config has them.
  # A gem whose suite runs over picoruby-vfs (picoruby-sqlite3 adds it under
  # TEST_TASK) is left to test:gems:picoruby: the host build has no vfs.
  return false if vm_type == 'host' && !host_build_config_gem_names.include?(spec.name)
  return false if vm_type == 'host' && depends_on_gem?(spec.build, spec, 'picoruby-vfs')

  true
end

def conflicts_with_gem?(build, spec, gem_name, seen = {})
  return false if seen[spec.name]
  seen[spec.name] = true
  return true if spec.conflicts.any? { |conflict| conflict[:gem] == gem_name }

  spec.dependencies.any? do |dependency|
    dependency_spec = load_dependency_spec(build, dependency)
    dependency_spec && conflicts_with_gem?(build, dependency_spec, gem_name, seen)
  end
end

def depends_on_gem?(build, spec, dependency_name, seen = {})
  return true if spec.name == dependency_name
  return false if seen[spec.name]
  seen[spec.name] = true

  spec.dependencies.any? do |dependency|
    next true if dependency[:gem] == dependency_name

    dependency_spec = load_dependency_spec(build, dependency)
    dependency_spec && depends_on_gem?(build, dependency_spec, dependency_name, seen)
  end
end

def load_dependency_spec(build, dependency)
  return build.gems[dependency[:gem]] if build.gems[dependency[:gem]]

  params = local_dependency_gem_params(dependency)
  return nil unless params

  spec = build.gem(params)
  spec&.setup
  spec
rescue => e
  warn "WARNING: Failed to load dependency #{dependency[:gem]} for test discovery: #{e.class}: #{e.message}"
  nil
end

def local_dependency_gem_params(dependency)
  params = dependency[:default]
  if params
    if params[:core]
      return params if File.directory?("#{MRUBY_ROOT}/mrbgems/#{params[:core]}")
    elsif params[:gemdir]
      return params if File.directory?(File.expand_path(params[:gemdir]))
    end
    return nil
  end

  gem_dir = "#{MRUBY_ROOT}/mrbgems/#{dependency[:gem]}"
  return { core: dependency[:gem] } if File.directory?(gem_dir)

  nil
end

def collect_test_rbfiles(spec, gem_path, vm_type)
  if spec.instance_variable_defined?(:@test_rbfiles)
    return Array(spec.test_rbfiles)
  end

  Array(spec.test_rbfiles)
end

def create_temp_build_config(base_config_name, gems, vm_type = nil)
  config_file = Tempfile.new(['test_config_', '.rb'])
  # Ruby deletes the file when it collects the Tempfile. The child rake
  # processes read the file by its path, so the Tempfile stays referenced
  # until this process ends.
  ($test_config_files ||= []) << config_file

  # Handle wasm-test specially since it uses a different base config
  if vm_type == 'wasm'
    base_config_name = 'picoruby-wasm-test.rb'
  elsif vm_type == 'host'
    base_config_name = 'default.rb'
  end

  base_config_path = File.expand_path("#{MRUBY_ROOT}/build_config/#{base_config_name}")
  config_content = File.read(base_config_path)

  # PICORB_AOT=1 builds the gems under test with picoruby-aot (twin run: the
  # same picotest suite against the cfunc versions of their typed methods).
  aot = ENV['PICORB_AOT'] && vm_type != 'femtoruby'
  # PICORB_AOT_WIDENED=1 also compiles the defs Spinel widened to untyped.
  aot_flags = ENV['PICORB_AOT_WIDENED'] ? "g.aot = true; g.aot_include_widened = true" : "g.aot = true"
  source = ->(gem) { gem[:dir] ? "gemdir: '#{gem[:dir]}'" : "core: '#{gem[:name]}'" }
  gem_line = ->(gem) { aot ? "conf.gem(#{source.call(gem)}) { |g| #{aot_flags} }" : "conf.gem #{source.call(gem)}" }
  if vm_type == 'wasm'
    # The gems under test go in after the wasm config's own gems and
    # gemboxes: a gem added before conf.picoruby initializes before the
    # core and fails at init (String#start_with? is not there yet). A gem
    # added twice keeps its first spec, so a gem the base config already
    # carries (funicular, the stdlib gembox) gets the AOT flags set on
    # that spec afterwards.
    names = gems.map { |gem| gem[:name] }
    injection_text = gems.map { |gem| "  #{gem_line.call(gem)}" }.join("\n") + "\n"
    if aot
      injection_text = "  conf.aot\n" + injection_text
      injection_text += "  conf.gems.each do |g|\n    next unless #{names.inspect}.include?(g.name)\n    #{aot_flags}\n  end\n"
    end
    config_content.sub!(/^end$/, injection_text + "end")
  elsif vm_type == 'host'
    # The gems under test are the host build's own
    # (gem_supported_for_test_target?), so only the runner's gem goes in. A
    # build of its own name, so that the rake clean of a test run leaves
    # build/host alone.
    config_content = host_config_renamed(config_content, "host-test")
    config_content.sub!(/^end$/, "  conf.gem core: 'picoruby-picotest'\nend")
  else
    injection_point = /conf\.(femtoruby|picoruby)/
    injection_text = gems.map { |gem| gem_line.call(gem) }.join("\n  ") + "\n  "
    injection_text = "conf.aot\n  " + injection_text if aot
    config_content.sub!(injection_point, injection_text + 'conf.\1')
  end

  config_file.write(config_content)
  config_file.close
  config_file.path
end

# The runner when a test of the gem failed, nil otherwise
def run_picotest_runner(gem, load_files)
  gem_name = gem[:name]
  gem_dir = gem[:dir] || File.expand_path("#{MRUBY_ROOT}/mrbgems/#{gem_name}")
  test_dir = File.join(gem_dir, 'test')

  unless Dir.exist?(test_dir)
    puts "WARNING: Test directory not found for #{gem_name}. Skipping."
    return nil
  end

  lib_name = gem[:require_name] || gem_name.sub(/^picoruby-/, '')

  puts "Target VM: #{ENV['PICORB_TEST_TARGET_VM']}"
  puts "Test directory: #{test_dir}"
  puts "Library to require: #{lib_name}"
  puts "Files to load: #{load_files.join(', ')}" unless load_files.empty?
  puts "Test files: #{gem[:test_rbfiles].join(', ')}" if gem[:test_rbfiles]

  ENV['RUBY'] = ENV['PICORB_TEST_TARGET_VM']

  runner = Picotest::Runner.new(test_dir, tmpdir: "/tmp", require_name: lib_name, load_files: load_files, load_path: gem_dir, entries: gem[:test_rbfiles])
  error_count = runner.run
  return 0 < error_count ? runner : nil
end
