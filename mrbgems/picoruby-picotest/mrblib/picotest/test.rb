# Picotest::Test - Base class for test cases.
# Used by BOTH CRuby and target VM (FemtoRuby/PicoRuby).
# - CRuby: Runner loads test files and calls list_tests to discover test_* methods.
# - Target VM: Actually executes assertions and collects results as JSON.

module Picotest

  class Skip < StandardError; end

  class Test

    def self.description(text)
    end

    def initialize
      @klass_name = self.class.to_s
      @doubles = []
      @result = {
         "success_count" => 0,
         "failures" => [],
         "exceptions" => [],
         "crashes" => [],
         "skipped_count" => 0,
         "skipped" => []
      }
    end

    attr_reader :result

    # The name of the running test, set by the script Picotest::Runner
    # generates. Not test_*: list_tests would take it for a test.
    attr_accessor :current_test

    def list_tests
      result = [] #: Array[Symbol]
      self.methods.each do |m|
        if m.to_s.start_with?('test_')
          result.unshift(m)
        end
      end
      result
    end

    # stub(obj).method_name() { return_value }
    def stub(doubled_obj)
      double = Picotest::Double._init(:stub, doubled_obj)
      @doubles << double
      double
    end

    def mock(doubled_obj)
      double = Picotest::Double._init(:mock, doubled_obj)
      @doubles << double
      double
    end

    def stub_any_instance_of(klass)
      if klass.class?
        double = Picotest::Double._init(:stub, klass, any_instance_of: true)
        @doubles << double
        double
      else
        raise TypeError, "Argument must be a class"
      end
    end

    def mock_any_instance_of(klass)
      if klass.class?
        double = Picotest::Double._init(:mock, klass, any_instance_of: true)
        @doubles << double
        double
      else
        raise TypeError, "Argument must be a class"
      end
    end

    def mock_methods
      #todo
    end

    def clear_doubles
      @doubles.each do |double|
        double.remove_singleton
      end
      $picotest_doubles = []
      @doubles = []
    end

    def setup
    end

    def teardown
    end

    # What the generated script calls after each test, passed or not
    def finish_test
      begin
        teardown
      rescue => e
        report_exception({method: @current_test, raise_message: "teardown #{e.class}: #{e.message}"})
      end
      clear_doubles
    end

    # The result as the generated script prints it. allow_nan: a failed
    # assertion reports its values, which may be Infinity or NaN. They may
    # be binary data too, which JSON cannot have.
    def result_json
      JSON.generate(@result, allow_nan: true)
    rescue JSON::GeneratorError
      JSON.generate(printable(@result), allow_nan: true)
    end

    # obj with each String that is not UTF-8 escaped as inspect does
    def printable(obj)
      if obj.is_a?(Hash)
        hash = {} #: Hash[untyped, untyped]
        keys = obj.keys
        i = 0
        while i < keys.size
          hash[printable(keys[i].to_s)] = printable(obj[keys[i]])
          i += 1
        end
        hash
      elsif obj.is_a?(Array)
        ary = [] #: Array[untyped]
        i = 0
        while i < obj.size
          ary << printable(obj[i])
          i += 1
        end
        ary
      else
        begin
          JSON.generate(obj, allow_nan: true)
          obj
        rescue JSON::GeneratorError
          obj.to_s.inspect[1..-2].to_s
        end
      end
    end

    def self.ruby_command
      ENV['RUBY'] || ENV['PICORUBY_COMMAND'] || ""
    end

    def self.picoruby?
      !femtoruby?
    end

    def self.femtoruby?
      ruby_command.include?("femtoruby")
    end

    def self.wasm?
      ruby_command.include?("wasm-runner")
    end

    def self.mruby?
      picoruby?
    end

    def self.mrubyc?
      femtoruby?
    end

    def ruby_command
      ENV['RUBY'] || ENV['PICORUBY_COMMAND'] || ""
    end

    def picoruby?
      !femtoruby?
    end

    def femtoruby?
      ruby_path = ENV['RUBY'] || ENV['PICORUBY_COMMAND'] || ""
      ruby_path.include?("femtoruby")
    end

    def wasm?
      ruby_command.include?("wasm-runner")
    end

    def run_script(script)
      picoruby_path = ENV['RUBY'] || ENV['PICORUBY_COMMAND']
      unless picoruby_path
        raise "RUBY or PICORUBY_COMMAND environment variable not set"
      end

      if RUBY_ENGINE == "mruby"
        GC.disable
        actual = Kernel.send(:`, "#{picoruby_path} -e '#{script}'").chomp.gsub("\r", "")
        GC.enable
      else
        actual = `#{picoruby_path} -e '#{script}'`.chomp
      end
      actual
    end

    alias_method :mruby?, :picoruby?

    alias_method :mrubyc?, :femtoruby?

    def assert(result)
      report(result, "Expected truthy but got falsy", nil, nil)
    end
    alias assert_true assert

    def assert_false(result)
      report(!result, "Expected falsy but got truthy", nil, nil)
    end

    def assert_nil(obj)
      report(obj.nil?, "Expected #{obj} to be nil", nil, obj)
    end

    def assert_not_nil(obj)
      report(!obj.nil?, "Expected #{obj} to not be nil", nil, obj)
    end

    def assert_equal(expected, actual)
      report(expected == actual, "Expected #{expected} but got #{actual}", expected, actual)
    end

    def assert_not_equal(expected, actual)
      report(expected != actual, "Expected #{expected} to be different from #{actual}", expected, actual)
    end

    def assert_raise(*exceptions, &block)
      if exceptions.empty?
        raise ArgumentError, "At least one exception class must be given"
      end
      message = if 1 < exceptions.size && exceptions[-1].is_a?(String)
        exceptions.pop
      end
      unless exceptions.all? { |e| e.class? }
        raise TypeError, "All arguments must be classes"
      end
      exception = exceptions.join(' || ')
      begin
        block.call
        report(false, "Expected #{exception} but nothing raised", exception, nil)
      rescue Exception => e
        if exceptions.include?(e.class) && (message.nil? || e.message == message)
          report(true, nil, nil, nil)
        else
          if message
            report(false, "Expected `#{message} (#{exception})` but got `#{e.message} (#{e.class})`", message, e)
          else
            report(false, "Expected #{exception} but got #{e.class}", exception, e.class)
          end
        end
      end
    end

    def assert_in_delta(expected, actual, delta = 0.001)
      report((expected - actual).abs < delta, "Expected #{expected} but got #{actual}", expected, actual)
    end

    def skip(reason = "")
      raise Picotest::Skip, reason
    end

    def report_skip(data)
      print "#{Picotest::YELLOW}S#{Picotest::RESET}"
      @result["skipped_count"] += 1
      @result["skipped"] << data
    end

    def report_exception(data)
      print "#{Picotest::RED}E#{Picotest::RESET}"
      @result["exceptions"] << data
    end

    # private

    def report(result, error_message, expected, actual)
      # caller is for a test run without the runner. On PicoRuby it has no
      # frames of the built-in picotest, so it cannot name the test there.
      method = @current_test || (caller(2, 1) or raise)[0]
      if result
        print "#{Picotest::GREEN}.#{Picotest::RESET}"
        @result["success_count"] += 1
      else
        print "#{Picotest::RED}F#{Picotest::RESET}"
        @result["failures"] << {
          method: method,
          error_message: error_message,
          expected: expected,
          actual: actual
        }
      end
    end
  end
end
