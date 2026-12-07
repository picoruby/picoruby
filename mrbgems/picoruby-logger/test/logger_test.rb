class LoggerTest < Picotest::Test
  # An IO that keeps what is written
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

  class PipeFormatter
    def call(severity, time, progname, msg)
      "#{severity}|#{progname}|#{msg}\n"
    end
  end

  def setup
    # The C methods of Machine are not there on the mruby/c test runner
    stub(Machine).uptime_formatted { "0d 00:00:00.00" }
    @sink = Sink.new
    @logger = Logger.new(@sink, level: :debug)
  end

  def written
    @logger.flush
    @sink.data
  end

  def test_severity_constants
    assert_equal(0, Logger::Severity::DEBUG)
    assert_equal(1, Logger::Severity::INFO)
    assert_equal(2, Logger::Severity::WARN)
    assert_equal(3, Logger::Severity::ERROR)
    assert_equal(4, Logger::Severity::FATAL)
    assert_equal(5, Logger::Severity::UNKNOWN)
    assert_equal(1, Logger::INFO)
    assert_equal(5, Logger::UNKNOWN)
  end

  def test_level_set_by_integer
    @logger.level = Logger::WARN
    assert_equal(:warn, @logger.level)
    assert_false(@logger.info("quiet"))
    assert_true(@logger.warn("loud"))
  end

  def test_level_set_by_string
    @logger.level = "ERROR"
    assert_equal(:error, @logger.level)
    @logger.level = "debug"
    assert_equal(:debug, @logger.level)
  end

  def test_level_out_of_range
    assert_raise(ArgumentError) { @logger.level = 6 }
  end

  def test_level_predicates
    @logger.level = :warn
    assert_false(@logger.debug?)
    assert_false(@logger.info?)
    assert_true(@logger.warn?)
    assert_true(@logger.error?)
    assert_true(@logger.fatal?)
  end

  def test_add_writes_the_entry
    assert_true(@logger.add(Logger::ERROR, "boom"))
    assert_true(written.end_with?(",E,boom\n"))
  end

  def test_add_below_the_level
    @logger.level = :error
    assert_true(@logger.add(Logger::INFO, "quiet"))
    assert_equal("", written)
  end

  def test_add_with_a_block
    @logger.add(Logger::INFO, nil, "prog") { "from block" }
    assert_true(written.end_with?(",I,prog: from block\n"))
  end

  def test_add_with_message_and_progname
    @logger.add(Logger::INFO, "msg", "prog")
    assert_true(written.end_with?(",I,prog: msg\n"))
  end

  def test_add_progname_alone_is_the_message
    @logger.add(Logger::INFO, nil, "just this")
    assert_true(written.end_with?(",I,just this\n"))
  end

  def test_add_nil_severity_is_unknown
    @logger.level = :fatal
    @logger.add(nil, "anyway")
    assert_true(written.end_with?(",A,anyway\n"))
  end

  def test_add_above_unknown_is_any
    @logger.add(7, "beyond")
    assert_true(written.end_with?(",A,beyond\n"))
  end

  def test_add_block_not_called_below_the_level
    @logger.level = :error
    called = false
    @logger.add(Logger::DEBUG) { called = true; "x" }
    assert_false(called)
  end

  def test_unknown
    @logger.level = :fatal
    assert_true(@logger.unknown("any"))
    assert_true(written.end_with?(",A,any\n"))
  end

  def test_log_is_add
    assert_true(@logger.log(Logger::WARN, "via log"))
    assert_true(written.end_with?(",W,via log\n"))
  end

  def test_progname
    @logger.progname = "app"
    assert_equal("app", @logger.progname)
    @logger.info("hi")
    assert_true(written.end_with?(",I,app: hi\n"))
  end

  def test_block_with_progname_argument
    @logger.debug("prog") { "lazy" }
    assert_true(written.end_with?(",D,prog: lazy\n"))
  end

  def test_block_without_argument
    @logger.info { "lazy" }
    assert_true(written.end_with?(",I,lazy\n"))
  end

  def test_false_message
    @logger.info(false)
    assert_true(written.end_with?(",I,false\n"))
  end

  def test_message_not_a_string
    @logger.info([1, 2])
    assert_true(written.end_with?(",I,[1, 2]\n"))
  end

  def test_formatter
    @logger.formatter = PipeFormatter.new
    @logger.progname = "app"
    @logger.warn("hi")
    @logger.add(nil, "any")
    assert_equal("WARN|app|hi\nANY|app|any\n", written)
  end

  def test_formatter_false_message
    @logger.formatter = PipeFormatter.new
    @logger.progname = "app"
    @logger.info(false)
    assert_equal("INFO|app|false\n", written)
  end

  def test_formatter_above_unknown_is_any
    @logger.formatter = PipeFormatter.new
    @logger.add(7, "beyond")
    assert_equal("ANY||beyond\n", written)
  end

  def test_formatter_default_format
    line = Logger::Formatter.new.call("INFO", Time.now, "prog", "msg")
    assert_equal("I, [", line[0, 4])
    assert_true(line.end_with?("]  INFO -- prog: msg\n"))
  end

  def test_formatter_datetime_format
    f = Logger::Formatter.new
    f.datetime_format = "%Y"
    assert_equal("%Y", f.datetime_format)
    line = f.call("ERROR", Time.now, nil, "msg")
    assert_equal("E, [#{Time.now.year} #", line[0, 10])
    assert_true(line.end_with?("] ERROR -- : msg\n"))
  end

  def test_formatter_exception
    # mruby/c makes "CL" of an exception class in a String
    skip "Class#to_s of an exception class on mruby/c" if femtoruby?
    line = Logger::Formatter.new.call("WARN", Time.now, "p", RuntimeError.new("bad"))
    assert_true(line.end_with?("p: bad (RuntimeError)\n\n"))
  end

  def test_formatter_object
    assert_true(Logger::Formatter.new.call("WARN", Time.now, "p", :sym).end_with?("p: :sym\n"))
  end
end
