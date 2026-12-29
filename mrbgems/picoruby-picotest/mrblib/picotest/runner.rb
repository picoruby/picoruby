# Picotest::Runner - Test orchestrator (CRuby only).
# Discovers test files, generates temporary scripts, spawns the target VM
# (FemtoRuby/PicoRuby) as a subprocess, and parses JSON results from stdout.

module Picotest
  class Runner

    TMPDIR = "/tmp"
    SEPARATOR = "----\n"

    def initialize(dir, filter: nil, tmpdir: TMPDIR, require_name: nil, load_files: [], load_path: nil, entries: nil)
      unless dir.start_with? "/"
        dir = File.join Dir.pwd, dir
      end
      puts "Running tests in #{dir}"
      @load_path = load_path
      @tmpdir = tmpdir
      @require_name = require_name
      @load_files = load_files
      @entries = entries || find_tests(dir, filter)
      @result = {}
      @test_classes = []
      @load_crashes = []
      # See README.md about ENV["RUBY"]
      @ruby_path = ENV["RUBY"] || RbConfig.ruby
      if @ruby_path.nil?
        raise "RbConfig.ruby is nil. Maybe running on baremetal?"
      end
    end

    def run
      load_tests(@entries)
      return summarize
    ensure
      @test_classes.each do |klass|
        Object.send(:remove_const, klass.to_s) if Object.const_defined?(klass.to_s)
      end
    end

    # Print only what failed, each with its test class. A caller that runs
    # many runners repeats the failures with this after the last one.
    def print_errors
      @result.each do |k, v|
        print_class_errors(v, "#{k}#")
      end
      print_load_crashes
    end

    # private

    # Embed a source file's content into the generated runner script instead of
    # emitting `load '<path>'`. The target VM (PicoRuby/FemtoRuby) evaluates the
    # generated script, but its own `load` resolves paths through whatever File
    # implementation is built in. A gem that replaces File with a VFS backed one
    # (e.g. picoruby-sqlite3 pulling in picoruby-vfs) can no longer reach the
    # host filesystem, so a runtime `load` of the host side test file fails.
    # Inlining the content sidesteps that: the code is already in the script the
    # C level runtime opened, so no host filesystem access is needed to load it.
    def embed_source(f, path)
      f.puts "# >>> embedded from #{path}"
      f.puts File.read(path)
      f.puts "# <<< embedded from #{path}"
    end

    def run_test(entry)
      test_classes = Object.constants.select{|c| c.to_s.end_with?('Test')}.map{|c| Object.const_get(c)}
      test_classes.reject! do |c|
        !c.class? || !c.ancestors.include?(Picotest::Test) || @test_classes.include?(c)
      end
      @test_classes += test_classes
      test_classes.each do |klass|
        test = klass.new
        tmpfile = "#{@tmpdir}/#{klass.to_s}.rb"
        File.open(tmpfile, "w") do |f|
          # in place, so that $: still names the load path
          f.puts "$LOAD_PATH.clear; $LOAD_PATH << '#{@load_path}'" if @load_path
          f.puts <<~KERNEL
            module Kernel
              alias :require_original :require
              def require(name)
                return require_original(name)
              rescue LoadError => e
                # ignore LoadError
              end
            end
          KERNEL
          f.puts "require 'picotest' # pre-built gem"
          f.puts <<~PICOTEST_COMPAT
            class Picotest::Test
              def femtoruby?
                (ENV['RUBY'] || ENV['PICORUBY_COMMAND'] || "").include?("femtoruby")
              end
              def picoruby?
                !femtoruby?
              end
              def wasm?
                RUBY_PLATFORM.include?("wasm")
              end
            end
          PICOTEST_COMPAT
          f.puts "\n# implementation and mock"
          @load_files.each do |file|
            embed_source(f, file)
          end
          if @require_name
            f.puts "\n# library to require"
            f.puts "require '#{@require_name}'"
          end
          f.puts "\n# test file to load"
          embed_source(f, entry)
          f.puts "\nmy_test = #{klass}.new"
          f.puts "puts"
          f.puts "print 'From #{entry}:'"
          # Keep the code for one test short: all of them make one irep, and
          # the compiler refuses a jump past 32 KB of it ("too big jump
          # offset"). What can be a method goes to Picotest::Test.
          test.list_tests.each do |t|
            f.puts "puts"
            f.puts "print '  #{klass.to_s}##{t} '"
            f.puts "my_test.current_test = '#{t}'"
            f.puts "begin"
            f.puts "  my_test.setup"
            f.puts "  my_test.#{t}"
            f.puts "rescue Picotest::Skip => e"
            f.puts "  my_test.report_skip({method: '#{t}', reason: e.message})"
            f.puts "rescue => e"
            f.puts "  my_test.report_exception({method: '#{t}', raise_message: e.message})"
            f.puts "ensure"
            f.puts "  my_test.finish_test"
            f.puts "end"
          end
          f.puts "puts"
          f.print 'puts "', SEPARATOR, '"', "\n"
          # allow_nan: a failed assertion reports its values, which may be
          # Infinity or NaN
          f.puts "puts JSON.generate(my_test.result, allow_nan: true)"
          f.puts "if RUBY_PLATFORM.include?(\"wasm\") && defined?(JS)"
          f.puts "  JS.eval(\"globalThis.__picotestDone = true\")"
          f.puts "end"
        end
        error_file = "#{@tmpdir}/#{klass.to_s}_error"
        File.open(error_file, "w") do |error|
          cmd = "#{@ruby_path} #{tmpfile}"
          puts "Running: #{cmd}"
          IO.popen(cmd, err: error.fileno) do |io|
            # The output is UTF-8 whatever the locale says (LC_ALL=C would
            # read it as US-ASCII), and a byte that is not UTF-8 in it (binary
            # data in a failure message) is replaced: split and JSON.parse
            # take valid UTF-8 only, and raising here would lose the whole
            # file's results as a crash in loading
            outputs = io.read&.force_encoding("UTF-8")&.scrub&.split("----\n") || []
            print Picotest::RESET
            puts outputs[0]
            print Picotest::RESET
            if outputs[1].nil?
              @result[klass.to_s] = empty_result
              @result[klass.to_s]["crashes"] << "Test runner exited before emitting Picotest result JSON"
            else
              @result[klass.to_s] = JSON.parse(outputs[1], allow_nan: true)
            end
          end
        end
        if $?.exitstatus != 0
          # the stderr of the crashed run and its status go into the CI log:
          # error_file stays on the machine that ran the tests
          stderr = FileTest.size?(error_file) ? File.open(error_file) { |e| e.read } : nil
          raise "Crash in running #{klass.to_s} tests (#{$?}).#{stderr ? "\n" + stderr : ""}"
        end
      end
    end

    def empty_result
      {
        "success_count" => 0,
        "failures" => [],
        "exceptions" => [],
        "crashes" => [],
        "skipped_count" => 0,
        "skipped" => []
      }
    end

    def summarize
      total_success = 0
      total_failure = 0
      total_exception = 0
      total_crash = 0
      total_skip = 0
      puts
      puts "Summary"
      puts
      @result.each do |k, v|
        total_success += v["success_count"]
        failure_count = v["failures"].size
        exception_count = v["exceptions"].size
        crash_count = v["crashes"].size
        skip_count = v["skipped_count"] || 0
        error_count = failure_count + exception_count + crash_count
        total_failure += failure_count
        total_exception += exception_count
        total_crash += crash_count
        total_skip += skip_count
        print (0 < error_count ? Picotest::RED : Picotest::GREEN)
        puts "#{k}:"
        puts "  success: #{v["success_count"]}, failure: #{failure_count}, exception: #{exception_count}, crash: #{crash_count}, skip: #{skip_count}"
        print_class_errors(v)
        (v["skipped"] || []).each do |e|
          print Picotest::YELLOW
          puts "  #{e["method"]}: skipped#{e["reason"].to_s.empty? ? "" : " (#{e["reason"]})"}"
          print Picotest::RESET
        end
        print Picotest::RESET
      end
      print_load_crashes
      puts
      total_error_count = total_failure + total_exception + total_crash + @load_crashes.size
      total_error_count == 0 ? print(Picotest::GREEN) : print(Picotest::RED)
      puts "Total: success: #{total_success}, failure: #{total_failure}, exception: #{total_exception}, crash: #{total_crash}, crash in loading: #{@load_crashes.size}, skip: #{total_skip}"
      puts Picotest::RESET
      return total_error_count
    end

    def print_class_errors(v, prefix = "")
      print Picotest::RED
      v["failures"].each do |e|
        puts "  #{prefix}#{e["method"]}: #{e["error_message"]}"
        puts "    expected: #{e["expected"].inspect}"
        puts "    actual:   #{e["actual"].inspect}"
      end
      v["exceptions"].each do |e|
        puts "  #{prefix}#{e["method"]}: #{e["raise_message"]}"
      end
      v["crashes"].each do |crash|
        puts "  #{prefix}crash:"
        crash.split("\n").each do |line|
          puts "    #{line}"
        end
      end
      print Picotest::RESET
    end

    def print_load_crashes
      @load_crashes.each do |crash|
        print Picotest::RED
        puts "Crash in loading: #{crash[:entry]}: #{crash[:message]}"
        print Picotest::RESET
      end
    end

    def load_tests(entries)
      entries.each do |entry|
        if entry.is_a? Array
          load_tests(entry)
        else
          begin
            load entry
            run_test(entry)
          rescue => e
            @load_crashes << {
              entry: entry,
              message: "#{e.class}: #{e.message}"
            }
          end
        end
      end
    end

    def find_tests(dir, filter)
      files = []
      Dir.foreach(dir) do |entry|
        next if entry == "." or entry == ".."
        next unless entry.end_with? "_test.rb"
        entry = File.join dir, entry
        if FileTest.directory?(entry)
          files << find_tests(entry, filter)
        else
          files << entry if filter.nil? || File.basename(entry).include?(filter)
        end
      end
      files
    end
  end
end
