require 'stringio'
require 'zlib'

MRuby::Gem::Specification.new('picoruby-shell') do |spec|
  spec.license = 'MIT'
  spec.author  = 'HASUMI Hitoshi'
  spec.summary = 'PicoRuby Shell library'
  # The tokenizer, the parser and the job setup compile with picoruby-aot:
  # on a pico2_w Shell::Parser takes 5.3 ms for "ls" and 32.9 ms for a
  # 33-character pipeline in the irep, 2.3 and 8.3 ms compiled. The
  # defs that wait for the scheduler (the exec path through
  # Sandbox#wait, the setup sleeps, getch) stay in the irep.
  spec.aot = true
  spec.aot_include_widened = true

  spec.add_dependency 'picoruby-require'
  spec.add_dependency 'picoruby-editor'
  spec.add_dependency 'picoruby-io-console'
  spec.add_dependency 'picoruby-sandbox'
  spec.add_dependency 'picoruby-env'
  spec.add_dependency 'picoruby-crc'
  spec.add_dependency 'picoruby-picomodem'
  spec.add_dependency 'picoruby-machine'
  spec.add_dependency 'picoruby-yaml'
  # Data: mruby's own gem on mruby, the small one on mruby/c
  if build.femtoruby?
    spec.add_dependency 'picoruby-data'
  else
    spec.add_dependency 'mruby-data', gemdir: "#{MRUBY_ROOT}/mrbgems/picoruby-mruby/lib/mruby/mrbgems/mruby-data"
  end
  spec.add_dependency 'picoruby-network'
  if build.posix?
    if build.femtoruby?
      spec.add_dependency 'picoruby-dir'
    elsif build.picoruby?
      mruby_gems = "#{MRUBY_ROOT}/mrbgems/picoruby-mruby/lib/mruby/mrbgems"
      spec.add_dependency 'mruby-dir', gemdir: "#{mruby_gems}/mruby-dir"
      # Kernel#system runs a command of the host, as CRuby's does, rather
      # than a job of this shell: mrblib/kernel.rb is left out. mruby-process
      # and the gems it needs are named here with their gemdir, since a bare
      # name would be fetched from the mgem list.
      spec.rbfiles -= ["#{dir}/mrblib/kernel.rb"]
      # and with the terminal handed to the command while it runs
      spec.rbfiles << "#{dir}/mrblib_host/system.rb"
      # File::Stat for ls, which mruby-io does not define. A build with
      # mruby's mruby-io-stat has the real one: the stand-in is left out
      # there, since it would define the class before that gem initializes
      # and its methods (size on a path File.stat never sets) would come
      # before the gem's. The block runs once the build config is read, so
      # a gem the config adds after this one is in build.gems.
      unless build.gems.any? { |g| g.name == "mruby-io-stat" }
        spec.rbfiles << "#{dir}/mrblib_host/file_stat.rb"
      end
      spec.add_dependency 'mruby-process-spawn', gemdir: "#{mruby_gems}/mruby-process-spawn"
      spec.add_dependency 'mruby-process', gemdir: "#{mruby_gems}/mruby-process"
      spec.add_dependency 'mruby-signal', gemdir: "#{mruby_gems}/mruby-signal"
      spec.add_dependency 'mruby-struct', gemdir: "#{mruby_gems}/mruby-struct"
      # The other tasks run while the command does: mruby-task-thread makes
      # Process.waitpid wait as a thread does, where mruby-process was
      # initialized before it, so it is named after mruby-process. It
      # brings Thread, Mutex and Queue too, and its Kernel#sleep and
      # IO.select.
      spec.add_dependency 'mruby-task-thread', gemdir: "#{mruby_gems}/mruby-task-thread"
      spec.add_dependency 'mruby-fiber', gemdir: "#{mruby_gems}/mruby-fiber"
    end
  end

  exe_dir = "#{build_dir}/shell_executables"
  if Dir.exist?(exe_dir)
    Dir.each_child(exe_dir) do |filename|
      filepath = File.join(exe_dir, filename)
      FileUtils.rm(filepath)
    end
  end

  executables_src = "#{build_dir}/shell_executables.c.inc"
  if File.exist?(executables_src)
    File.delete(executables_src)
  end
  cc.include_paths << build_dir

  executable_mrbfiles = Array.new
  executable_dir = "#{build_dir}/shell_executables"
  directory executable_dir
  available = Dir.glob("#{dir}/shell_executables/*.rb").map { _1.pathmap('%n') }
  selected = build.shell_executables&.map(&:to_s)
  if selected
    unknown = selected - available
    unless unknown.empty?
      raise "shell_executables: no such executable: #{unknown.join(', ')}"
    end
  end
  (selected || available).uniq.sort.each do |name|
    rbfile = "#{dir}/shell_executables/#{name}.rb"
    mrbfile = "#{executable_dir}/#{rbfile.pathmap('%n')}.c"
    # build.mrbcfile: the compiler of this build (bin/mrbc of the host
    # build) must exist before an executable is compiled; without the
    # prerequisite a build that makes both (the picotest binary) runs
    # this task first and finds no mrbc.
    file mrbfile => [rbfile, executable_dir, executables_src, build.mrbcfile] do |t|
      File.open(t.name, 'w') do |f|
        mrbc.compile_options = "--remove-lv -B%{funcname} -o-"
        mrbc.run(f, t.prerequisites[0], "executable_#{t.name.pathmap("%n").gsub('-', '_')}", cdump: false)
      end
    end
    executable_mrbfiles << { mrbfile: mrbfile, rbfile: rbfile }
    objfile = "#{build_dir}/shell_executables/#{rbfile.pathmap('%n')}.o"
    file objfile => mrbfile
    build.libmruby_objs << objfile
  end

  file executables_src => [build.mrbcfile] do |t|
    mkdir_p File.dirname t.name
    pathmap = File.read("#{dir}/shell_executables/_path.txt").lines.map(&:chomp).map do
      pn = Pathname.new(_1)
      { dir: pn.dirname.to_s, basename: pn.basename.to_s }
    end
    open(t.name, 'w') do |f|
      executable_mrbfiles.each do |vm_code|
        Rake::FileTask[vm_code[:mrbfile]].invoke
        f.puts "#include \"#{vm_code[:mrbfile]}\""
      end
      f.puts
      f.puts "static shell_executables executables[] = {"
      executable_mrbfiles.each do |vm_code|
        tmpmrb = "#{vm_code[:mrbfile]}.crc.mrb"
        crc = File.open(tmpmrb, 'w+b') do |tmp|
          mrbc.compile_options = "--remove-lv -o-"
          mrbc.run(tmp, vm_code[:rbfile], "", cdump: false)
          tmp.rewind
          Zlib.crc32(tmp.read.chomp)
        end
        rm_f tmpmrb
        basename = File.basename(vm_code[:mrbfile], ".c")
        dirname = pathmap.find { _1[:basename] == basename }[:dir]
        line = "  {\"#{dirname}/#{basename}\", executable_#{basename.gsub('-', '_')}, #{crc}},"
        f.puts line
      end
      f.puts "  {NULL, NULL} /* sentinel */"
      f.puts "};"
    end
  end

end
