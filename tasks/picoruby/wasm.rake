namespace :wasm do
  picoruby_npm_dir = "mrbgems/picoruby-wasm/npm/picoruby"
  mrbc_npm_dir = "mrbgems/picoruby-wasm/npm/mrbc"
  npm_registry = "https://registry.npmjs.org/"

  picoruby_version = lambda do
    File.read("include/version.h").match(/#define PICORUBY_VERSION "(.+?)"/)[1]
  end

  publish_picoruby_npm = lambda do |version, tag, source_variant|
    require 'json'
    require 'tmpdir'

    Dir.mktmpdir("picoruby-wasm-npm-") do |tmp_dir|
      package_dir = File.join(tmp_dir, "picoruby")
      FileUtils.cp_r(picoruby_npm_dir, package_dir)

      unless source_variant == "dist"
        source_dir = File.join(picoruby_npm_dir, source_variant)
        dist_dir = File.join(package_dir, "dist")
        FileUtils.rm_rf(dist_dir)
        FileUtils.mkdir_p(dist_dir)
        %w[init.iife.js picoruby.js picoruby.wasm].each do |fname|
          FileUtils.copy_file(File.join(source_dir, fname), File.join(dist_dir, fname))
        end
        # The gems of IRB for Binding#irb, in the debug package only
        irb_gems = File.join(source_dir, "irb-gems.json")
        if source_variant == "debug"
          raise "#{irb_gems} is missing: run `rake wasm:irb_gems`" unless File.file?(irb_gems)
          FileUtils.copy_file(irb_gems, File.join(dist_dir, "irb-gems.json"))
        end
      end

      package_json_path = File.join(package_dir, "package.json")
      pkg = JSON.parse(File.read(package_json_path))
      pkg["version"] = version
      File.write(package_json_path, JSON.generate(pkg))

      FileUtils.cd package_dir do
        sh "npm publish --access public --tag #{tag} --registry=#{npm_registry}"
      end
    end
  end

  publish_mrbc_npm = lambda do |version|
    require 'json'
    require 'tmpdir'

    Dir.mktmpdir("mrbc-npm-") do |tmp_dir|
      package_dir = File.join(tmp_dir, "mrbc")
      FileUtils.cp_r(mrbc_npm_dir, package_dir)

      package_json_path = File.join(package_dir, "package.json")
      pkg = JSON.parse(File.read(package_json_path))
      pkg["version"] = version
      File.write(package_json_path, JSON.generate(pkg))

      FileUtils.cd package_dir do
        sh "npm publish --access public --registry=#{npm_registry}"
      end
    end
  end

  # Each binary has the version and the commit it was built from in its
  # description. A binary of an earlier build stops the publish.
  check_release_artifacts = lambda do |version|
    revision = `git log -1 --format=%h`.strip
    picoruby_marks = ["picoruby #{version} (", "revision #{revision})"]
    artifacts = {
      "#{picoruby_npm_dir}/dist/picoruby.wasm" => picoruby_marks,
      "#{picoruby_npm_dir}/debug/picoruby.wasm" => picoruby_marks,
      "#{mrbc_npm_dir}/dist/mrbc.wasm" => [" #{revision})"]
    }
    errors = []
    artifacts.each do |path, marks|
      unless File.file?(path)
        errors << "#{path} is missing"
        next
      end
      binary = File.binread(path)
      marks.each do |mark|
        errors << "#{path} does not have #{mark.inspect}" unless binary.include?(mark)
      end
    end
    irb_gems = "#{picoruby_npm_dir}/debug/irb-gems.json"
    errors << "#{irb_gems} is missing" unless File.file?(irb_gems)
    unless errors.empty?
      abort "The WASM artifacts are not of #{version} (#{revision}):\n  " \
            "#{errors.join("\n  ")}\nRun `rake wasm:build_release_binaries` first."
    end
    puts "The WASM artifacts are of #{version} (#{revision})."
  end

  # PICORB_DEBUG changes the compile flags of the whole library, so
  # each mode gets a clean build in its own build directory.
  clean_build_picoruby = lambda do |debug|
    env = debug ? "PICORB_DEBUG=1 " : ""
    sh "CONFIG=picoruby-wasm #{env}rake clean"
    sh "CONFIG=picoruby-wasm #{env}rake"
    Rake::Task["wasm:irb_gems"].invoke if debug
  end

  desc "Build mrbc WASM"
  task :build_mrbc do
    sh "CONFIG=mrbc-wasm PICORB_DEBUG=1 rake"
    FileUtils.mkdir_p("#{mrbc_npm_dir}/debug")
    FileUtils.mkdir_p("#{mrbc_npm_dir}/dist")
    sh "cp build/mrbc-wasm/bin/mrbc.js #{mrbc_npm_dir}/debug/"
    sh "cp build/mrbc-wasm/bin/mrbc.wasm #{mrbc_npm_dir}/debug/"
    sh "cp build/mrbc-wasm/bin/mrbc.js #{mrbc_npm_dir}/dist/"
    sh "cp build/mrbc-wasm/bin/mrbc.wasm #{mrbc_npm_dir}/dist/"
  end

  desc "Build debug PicoRuby WASM into npm/picoruby/debug and mrbc WASM"
  task :build_debug => [:build_mrbc, :irb_gems] do
    sh "CONFIG=picoruby-wasm PICORB_DEBUG=1 rake"
  end

  # The Ruby files of IRB and its gems for Binding#irb of the debug build
  # (picoruby-wasm-irb), which fetches them from beside picoruby.js: one
  # JSON object of the path of each file under the gem directory and its
  # text. The gems are those of the Gemfile.lock of picoirb, which
  # `rake picoirb:gems` fetches; only the text files of their require_paths
  # go in, with their gemspecs. A binary file, such as a font of the HTML
  # templates of rdoc, stays out: Ruby code does not load it.
  desc "Make npm/picoruby/debug/irb-gems.json, the gems of IRB for the debug build"
  task :irb_gems do
    require 'json'
    require 'bundler'
    gem_dir = File.expand_path("build/irb-gems")
    lockfile = "mrbgems/picoruby-bin-picoirb/Gemfile.lock"
    sh "rake picoirb:gems GEM_DIR=#{gem_dir}"
    files = {}
    skipped = 0
    Bundler::LockfileParser.new(File.read(lockfile)).specs.each do |s|
      full_name = "#{s.name}-#{s.version}"
      spec_path = "specifications/#{full_name}.gemspec"
      files[spec_path] = File.read(File.join(gem_dir, spec_path))
      spec = Gem::Specification.load(File.join(gem_dir, spec_path))
      spec.require_paths.each do |require_path|
        base = File.join(gem_dir, "gems", full_name)
        Dir.glob("#{base}/#{require_path}/**/*").sort.each do |path|
          next unless File.file?(path)
          text = File.binread(path).force_encoding(Encoding::UTF_8)
          unless text.valid_encoding? && !text.include?("\0")
            skipped += 1
            next
          end
          files[path.delete_prefix("#{gem_dir}/")] = text
        end
      end
    end
    output = File.join(picoruby_npm_dir, "debug", "irb-gems.json")
    File.write(output, JSON.generate(files))
    puts "#{output}: #{files.size} files, #{File.size(output)} bytes (#{skipped} binary files left out)"
  end

  desc "Build production PicoRuby WASM into npm/picoruby/dist"
  task :build_prod do
    sh "CONFIG=picoruby-wasm rake"
  end

  desc "Clean-build mrbc plus production and debug PicoRuby WASM"
  task :build_release_binaries do
    sh "CONFIG=mrbc-wasm rake clean"
    Rake::Task["wasm:build_mrbc"].invoke
    clean_build_picoruby.call(false)
    clean_build_picoruby.call(true)
  end

  desc "Build all WASM artifacts required by Funicular release"
  task :build_release_artifacts => :build_release_binaries do
    sh "MRUBY_CONFIG=picoruby-wasm-test rake clean"
    sh "MRUBY_CONFIG=picoruby-wasm-test rake all"
  end

  desc "Clean PicoRuby WASM build"
  task :clean do
    # PICORB_DEBUG changes the compile flags of the whole library, so
    # debug and prod use separate build directories (the build_config
    # appends a -debug suffix); clean both.
    sh "CONFIG=picoruby-wasm rake clean"
    sh "CONFIG=picoruby-wasm PICORB_DEBUG=1 rake clean"
    sh "CONFIG=mrbc-wasm rake clean"
  end

  namespace :npm do
    desc "Login to npm (if not already logged in)"
    task :login do
      sh "npm login --registry=#{npm_registry}"
    end

    desc "Check if logged in to npm"
    task :whoami do
      sh "npm whoami --registry=#{npm_registry}"
    rescue RuntimeError
      abort "Not logged in to npm. Run `rake wasm:npm:login` first."
    end

    desc "Check that the WASM artifacts are of this version and commit"
    task :check do
      check_release_artifacts.call(picoruby_version.call)
    end

    # No build here: the packages get the binaries that
    # wasm:build_release_binaries made and that were checked after it.
    desc "Publish versioned production and debug npm packages (build with wasm:build_release_binaries first)"
    task :publish => [:whoami, :check] do
      version = picoruby_version.call
      debug_version = "#{version}-debug"
      publish_mrbc_npm.call(version)
      publish_picoruby_npm.call(version, "latest", "dist")
      publish_picoruby_npm.call(debug_version, "debug", "debug")
    end

    desc "Build and publish head production and debug npm packages"
    task :publish_head => :whoami do
      date_suffix = Time.now.strftime('%Y%m%d')
      base_version = picoruby_version.call
      head_version = "#{base_version}-head.#{date_suffix}"
      debug_version = "#{base_version}-head-debug.#{date_suffix}"
      clean_build_picoruby.call(false)
      publish_picoruby_npm.call(head_version, "head", "dist")
      clean_build_picoruby.call(true)
      publish_picoruby_npm.call(debug_version, "head-debug", "debug")
    end

    desc "Check PicoRuby WASM npm versions"
    task :versions do
      print "PicoRuby WASM versions:"
      sh "npm view @picoruby/wasm-wasi versions"
      print "mrbc WASM versions:"
      sh "npm view @picoruby/mrbc versions"
    end
  end

  task :npm_login => "wasm:npm:login"
  task :npm_whoami => "wasm:npm:whoami"
  task :release => "wasm:npm:publish"
  task :build_release_head => "wasm:npm:publish_head"
  task :versions => "wasm:npm:versions"

  desc "Start local server for PicoRuby WASM"
  task :server do
    demo_dir = "mrbgems/picoruby-wasm/demo"
    sh "./bin/mrbc -o #{demo_dir}/www/ruby/app.mrb #{demo_dir}/www/ruby/tutorial_helper.rb #{demo_dir}/www/ruby/tutorial_main.rb"
    sh "./#{demo_dir}/bin/server.rb"
  end

  desc "Create ZIP package of the Chrome extension for Web Store submission"
  task :zip_debugger do
    require 'json'
    manifest = JSON.parse(File.read("mrbgems/picoruby-wasm/debugger/manifest.json"))
    version = manifest["version"]
    output = File.expand_path("picoruby-debugger-#{version}.zip")
    FileUtils.rm_f(output)
    FileUtils.cd "mrbgems/picoruby-wasm/debugger" do
      sh "zip -r #{output} . " \
         "-x './README.md' " \
         "-x './picoruby-wasm-privacy-policy.html'"
    end
    puts "Created: picoruby-debugger-#{version}.zip"
  end

end
