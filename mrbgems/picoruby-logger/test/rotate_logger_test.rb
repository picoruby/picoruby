class RotateLoggerTest < Picotest::Test
  class Sink
    attr_reader :data

    def initialize
      @data = ""
    end

    def write(str)
      @data << str
      str.size
    end

    def close
    end
  end

  # A RotateLogger over a Sink, with no files to rotate; it counts the
  # calls of rotate. The runner lists the tests where the gem is not loaded.
  if Object.const_defined?(:RotateLogger)
    class SinkRotateLogger < RotateLogger
      attr_reader :rotations

      def initialize(sink)
        @interval = 3600
        @timestamp = Time.now.to_i
        @logger = Logger.new(sink, level: :debug)
        @rotations = 0
      end

      def rotate
        @rotations += 1
      end
    end
  end

  def setup
    # The C methods of Machine are not there on the mruby/c test runner
    stub(Machine).uptime_formatted { "0d 00:00:00.00" }
    @sink = Sink.new
    @logger = SinkRotateLogger.new(@sink)
  end

  def written
    @logger.flush
    @sink.data
  end

  def test_warn
    assert_true(@logger.warn("careful"))
    assert_true(written.end_with?(",W,careful\n"))
  end

  def test_each_level
    @logger.debug("d")
    @logger.info("i")
    @logger.error("e")
    @logger.fatal("f")
    lines = written
    assert_true(lines.include?(",D,d\n"))
    assert_true(lines.include?(",I,i\n"))
    assert_true(lines.include?(",E,e\n"))
    assert_true(lines.include?(",F,f\n"))
  end

  def test_block
    @logger.warn("prog") { "lazy" }
    assert_true(written.end_with?(",W,prog: lazy\n"))
  end

  def test_level
    @logger.level = :error
    assert_false(@logger.warn("quiet"))
    assert_equal("", written)
  end

  def test_level_by_severity_and_string
    @logger.level = Logger::ERROR
    assert_false(@logger.warn("quiet"))
    @logger.level = "warn"
    assert_true(@logger.warn("loud"))
    assert_true(written.end_with?(",W,loud\n"))
  end

  def test_unknown
    @logger.level = :fatal
    assert_true(@logger.unknown("any"))
    assert_equal(1, @logger.rotations)
    assert_true(written.end_with?(",A,any\n"))
  end

  def test_add
    assert_true(@logger.add(Logger::ERROR, "boom", "prog"))
    assert_equal(1, @logger.rotations)
    assert_true(written.end_with?(",E,prog: boom\n"))
  end

  def test_add_with_a_block
    @logger.add(Logger::INFO) { "lazy" }
    assert_true(written.end_with?(",I,lazy\n"))
  end

  def test_log
    assert_true(@logger.log(Logger::WARN, "via log"))
    assert_equal(1, @logger.rotations)
    assert_true(written.end_with?(",W,via log\n"))
  end

  def test_predicates
    @logger.level = :warn
    assert_false(@logger.debug?)
    assert_false(@logger.info?)
    assert_true(@logger.warn?)
    assert_true(@logger.error?)
    assert_true(@logger.fatal?)
    assert_equal(0, @logger.rotations)
  end
end
