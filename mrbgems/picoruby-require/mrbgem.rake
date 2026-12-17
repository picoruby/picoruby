require 'erb'

MRuby::Gem::Specification.new('picoruby-require') do |spec|
  spec.license = 'MIT'
  spec.author  = 'HASUMI Hitoshi'
  spec.summary = 'PicoRuby require gem'

  spec.add_dependency 'picoruby-sandbox'

  if build.femtoruby?
    if build.posix?
      # TODO: in Wasm, you may need to implement File class with File System Access API
      spec.add_dependency 'picoruby-posix-io'
    else
      spec.add_dependency 'picoruby-vfs'
      spec.add_dependency 'picoruby-littlefs'
    end
  end

  mrbgems_dir = File.expand_path "..", build_dir

  # picogems to be required in Ruby
  picogems = Hash.new
  mgems = Array.new
  # The gems the build initializes on require instead of at boot (mruby's
  # spec.lazy_init; the mruby VM only): the name require takes => the
  # mrbgem name, for mrb_gem_init_by_name(). They are not loaded features
  # at boot, and extern initializes them.
  lazy_gems = Hash.new
  # The CRuby feature that an mruby gem stands for, required under that
  # name too: a CRuby library says require "monitor", not "task-monitor"
  cruby_features = {
    "task-thread" => "thread",
    "task-monitor" => "monitor",
  }
  task :collect_gems => "#{mrbgems_dir}/gem_init.c" do
    # mruby initializes a lazy gem's lazy dependencies along with it, not
    # through require: a file of the dependency's name on the load path and
    # the built-in would be mixed, one over the other by the order of the
    # requires. Until the dependency goes through require, refuse it.
    build.gems.each do |gem|
      next unless gem.lazy_init
      gem.dependencies.each do |dep|
        dep_gem = build.gems[dep[:gem]]
        next unless dep_gem && dep_gem.lazy_init
        fail "#{gem.name} and its dependency #{dep_gem.name} are both lazy_init: picoruby-require does not initialize a lazy dependency through require yet, so only one of them can be"
      end
    end
    build.gems.each do |gem|
      if gem.name.start_with?("picoruby-") && !gem.name.start_with?("picoruby-bin-")
        gem_name = gem.name.sub(/\Apicoruby-?/,'')
        mrbfile = "#{mrbgems_dir}/#{gem.name}/mrblib/#{gem_name}.c"
        src_dir = "#{gem.dir}/src"
        initializer = if Dir.exist?(src_dir) && !Dir.empty?(src_dir)
                        "mrbc_#{gem_name}_init".gsub('-','_')
                      else
                        "NULL"
                      end
        require_name = gem.require_name || File.basename(mrbfile, ".c")
        picogems[require_name] = {
          mrbfile: mrbfile,
          initializer: initializer
        }
        # built in, as the mruby gems are: require only says so
        mgems.concat(gem.require_features)
        if gem.lazy_init
          lazy_gems[require_name] = gem.name
          gem.require_features.each { |feature| lazy_gems[feature] = gem.name }
        end
        rbfiles = Dir.glob("#{gem.dir}/mrblib/**/*.rb").sort
        unless rbfiles.empty?
          # The mrbc binary is a prerequisite, as it is for every gem's
          # gem_init.c (lib/mruby/gem.rb). Without it, this task runs before
          # mrbc is built when the gem list puts picoruby-require early.
          file mrbfile => [build.mrbcfile, *rbfiles] do |t|
            mkdir_p File.dirname(t.name)
            File.open(t.name, 'w') do |f|
              name = "picogem_#{File.basename(t.name, ".c").gsub('-','_')}"
              mrbc.run(f, rbfiles, name, cdump: false)
              if initializer != "NULL"
                f.puts
                f.puts "void #{initializer}(mrbc_vm *vm);"
              end
            end
          end
        end
      elsif gem.name.start_with?("mruby-")
        mgem = gem.name.sub(/\Amruby-?/,'')
        mgems << mgem
        mgems << cruby_features[mgem] if cruby_features[mgem]
        if gem.lazy_init
          lazy_gems[mgem] = gem.name
          lazy_gems[cruby_features[mgem]] = gem.name if cruby_features[mgem]
        end
      end
    end
  end

  build.libmruby_objs << objfile("#{mrbgems_dir}/picogem_init")
  file objfile("#{mrbgems_dir}/picogem_init") => ["#{mrbgems_dir}/picogem_init.c"]

  file "#{mrbgems_dir}/picogem_init.c" => [*picogems.values.map{_1[:mrbfile]}, MRUBY_CONFIG, __FILE__, :collect_gems] do |t|
    picogems.each do |_require_name, v|
      if Rake::Task.task_defined?(v[:mrbfile])
        Rake::FileTask[v[:mrbfile]].invoke
      end
    end
    template_path = if build.picoruby?
                      File.join(spec.dir, "templates/mruby/picogem_init.c.erb")
                    else
                      File.join(spec.dir, "templates/mrubyc/picogem_init.c.erb")
                    end
    template = ERB.new(File.read(template_path), trim_mode: "%-")
    File.write(t.name, template.result(binding))
  end
end

