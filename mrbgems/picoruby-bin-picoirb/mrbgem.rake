MRuby::Gem::Specification.new 'picoruby-bin-picoirb' do |spec|
  spec.license = 'MIT'
  spec.author  = 'HASUMI Hitoshi'
  spec.summary = 'picoirb: IRB of CRuby on the host build'

  unless build.picoruby?
    raise "picoruby-bin-picoirb needs the mruby VM (#{build.name})"
  end

  spec.add_dependency 'mruby-compiler'
  spec.add_dependency 'picoruby-rubygems'
  spec.add_dependency 'picoruby-prism'

  # The app (tools/mrblib/app.rb) as an irep, and the lock as a C string:
  # both are in the executable, since an installed picoirb has no source
  # tree beside it. The names are picoirb's own: picoruby-bin-r2p2 puts
  # its directory of an app.c on the include path of the whole build.
  app_dir = "#{build_dir}/tools/mrblib"
  directory app_dir
  spec.cc.include_paths << app_dir

  app_rb = "#{dir}/tools/mrblib/app.rb"
  app_src = "#{app_dir}/picoirb_app.c"
  file app_src => [app_dir, app_rb] do |t|
    File.open(t.name, "w") do |f|
      mrbc.run f, app_rb, "picoirb_app", cdump: false
    end
  end

  lockfile = "#{dir}/Gemfile.lock"
  lock_src = "#{app_dir}/picoirb_lockfile.c"
  file lock_src => [app_dir, lockfile] do |t|
    lines = File.read(lockfile).each_line.map do |line|
      "  \"#{line.chomp.gsub(/["\\]/) { "\\#{$&}" }}\\n\""
    end
    File.write(t.name, "static const char picoirb_lockfile[] =\n#{lines.join("\n")};\n")
  end

  exec = exefile("#{build.build_dir}/bin/picoirb")
  picoirb_src = "#{dir}/tools/picoirb/picoirb.c"
  picoirb_obj = objfile(picoirb_src.pathmap("#{build_dir}/tools/picoirb/%n"))
  file picoirb_obj => [app_src, lock_src, picoirb_src, "#{MRUBY_ROOT}/include/picoruby.h"] do |t|
    cc.run t.name, picoirb_src
  end
  file exec => [picoirb_obj, build.libmruby_static] do |f|
    build.linker.run f.name, f.prerequisites
  end
  build.bins << 'picoirb'

  # The gems of the lock, into the directory picoirb looks in first
  # (lib/picoruby/gems beside its bin/). Each gem is fetched with CRuby's
  # `gem fetch`, checked against the lock's checksum, and unpacked with its
  # gemspec; nothing is compiled, since picoirb reads Ruby files only.
  gem_dir_default = "#{build.build_dir}/lib/picoruby/gems"
  unless Rake::Task.task_defined?("picoirb:gems")
    desc "install the gems picoirb runs (GEM_DIR=dir, default build/host/lib/picoruby/gems)"
    task "picoirb:gems" do
      require "bundler"
      require "digest"
      require "rubygems/package"
      gem_dir = File.expand_path(ENV["GEM_DIR"] || gem_dir_default)
      text = File.read(lockfile)
      lock = Bundler::LockfileParser.new(text)
      cache_dir = File.join(gem_dir, "cache")
      gems_dir = File.join(gem_dir, "gems")
      specs_dir = File.join(gem_dir, "specifications")
      mkdir_p [cache_dir, gems_dir, specs_dir]
      lock.specs.each do |s|
        full_name = "#{s.name}-#{s.version}"
        spec_file = File.join(specs_dir, "#{full_name}.gemspec")
        target = File.join(gems_dir, full_name)
        next if File.file?(spec_file) && Dir.exist?(target)
        gem_file = File.join(cache_dir, "#{full_name}.gem")
        unless File.file?(gem_file)
          sh "gem", "fetch", s.name, "--version", s.version.to_s, "--platform", "ruby", chdir: cache_dir
        end
        sum = text[/^  #{Regexp.escape(s.name)} \(#{Regexp.escape(s.version.to_s)}\) sha256=(\h+)$/, 1]
        if sum.nil? || Digest::SHA256.file(gem_file).hexdigest != sum
          rm_f gem_file
          raise "#{full_name}.gem does not match the checksum in #{lockfile}"
        end
        package = Gem::Package.new(gem_file)
        rm_rf target
        package.extract_files(target)
        File.write(spec_file, package.spec.to_ruby)
        puts "installed #{full_name}"
      end
      puts "picoirb gems are in #{gem_dir}"
    end
  end
end
