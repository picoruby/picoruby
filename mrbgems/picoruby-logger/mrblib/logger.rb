# PicoRuby Simple Logger class implementation
# Usage:
#  logger = Logger.new("filename.log", level: :info)
#  logger.info("This is an info message")
#  logger.debug("This is a debug message") # Will not be logged if level is :info
#  logger.fatal("Unrecoverable error occurred!")
#  logger.close

require 'time'

class Logger
  # The severities of CRuby's Logger: level= and add take them
  module Severity
    DEBUG = 0
    INFO = 1
    WARN = 2
    ERROR = 3
    FATAL = 4
    UNKNOWN = 5
  end
  DEBUG = Severity::DEBUG
  INFO = Severity::INFO
  WARN = Severity::WARN
  ERROR = Severity::ERROR
  FATAL = Severity::FATAL
  UNKNOWN = Severity::UNKNOWN

  LOG_LEVELS = [ :debug, :info, :warn, :error, :fatal, :unknown ]
  # The names CRuby's Logger gives the severities, for a formatter
  SEV_LABEL = [ "DEBUG", "INFO", "WARN", "ERROR", "FATAL", "ANY" ]
  DEFAULT_BUFFER_MAX = 32
  DEFAULT_TRAILING_LINES = 5

  def initialize(io_or_filename, level: :info, buffer_max: DEFAULT_BUFFER_MAX, trailing_lines: DEFAULT_TRAILING_LINES)
    @buffer_max = buffer_max
    @buffer = []
    @trailing_lines = trailing_lines
    @trailing_counter = 0
    @trailing_active = false
    if io_or_filename.is_a?(String)
      @io = File.open(io_or_filename, "a")
    elsif io_or_filename.respond_to?(:write)
      @io = io_or_filename
    else
      raise ArgumentError, "Invalid argument: must be a filename or IO object"
    end
    @fsync_supported = @io.respond_to?(:fsync)
    @open = true
    @progname = nil
    @formatter = nil
    update_level(level)
    update_flush_level(:warn)
  end

  attr_accessor :trailing_lines

  # Shown before each message. A formatter, which answers
  # call(severity, time, progname, msg) as Logger::Formatter does, makes
  # the entries instead of the format of this Logger.
  attr_accessor :progname, :formatter

  def close
    flush
    @io.close if @io.respond_to?(:close)
    @open = false
  end

  def level=(level_name)
    update_level(level_name)
  end

  def level
    LOG_LEVELS[@level_num]
  end

  def flush_level=(level_name)
    update_flush_level(level_name)
  end

  def flush_level
    LOG_LEVELS[@flush_level_num]
  end

  # Each answers true when the entry is written. They are methods, not
  # method_missing: mruby-io's Kernel#warn, a private method, would take
  # logger.warn
  def debug(progname = nil, &block)
    __add(DEBUG, nil, progname, &block)
  end

  def info(progname = nil, &block)
    __add(INFO, nil, progname, &block)
  end

  def warn(progname = nil, &block)
    __add(WARN, nil, progname, &block)
  end

  def error(progname = nil, &block)
    __add(ERROR, nil, progname, &block)
  end

  def fatal(progname = nil, &block)
    __add(FATAL, nil, progname, &block)
  end

  def unknown(progname = nil, &block)
    __add(UNKNOWN, nil, progname, &block)
  end

  def debug?
    @level_num <= DEBUG
  end

  def info?
    @level_num <= INFO
  end

  def warn?
    @level_num <= WARN
  end

  def error?
    @level_num <= ERROR
  end

  def fatal?
    @level_num <= FATAL
  end

  # As CRuby's Logger#add: a severity of nil is UNKNOWN. Without a message,
  # the block gives it, or else progname is the message.
  def add(severity, message = nil, progname = nil, &block)
    __add(severity || UNKNOWN, message, progname, &block)
    true
  end

  def log(severity, message = nil, progname = nil, &block)
    add(severity, message, progname, &block)
  end

  def flush
    return unless @open
    while buf = @buffer.shift
      @io.write buf
      @io.write "\n"
      @io.fsync if @fsync_supported
    end
  end

  private

  def update_level(level_name)
    unless level_num = level_index(level_name)
      raise ArgumentError, "Invalid log level: #{level_name}"
    end
    @level_num = level_num
  end

  def update_flush_level(level_name)
    unless level_num = level_index(level_name)
      raise ArgumentError, "Invalid flush level: #{level_name}"
    end
    @flush_level_num = level_num
  end

  # A Symbol, a String of either case, or a Severity
  def level_index(level)
    if level.is_a?(Integer)
      0 <= level && level < LOG_LEVELS.size ? level : nil
    else
      LOG_LEVELS.index(level.to_s.downcase.to_sym)
    end
  end

  # true when the entry is written
  def __add(level_num, message, progname, &block)
    unless @open
      raise IOError, "Logger is closed"
    end
    return false if level_num < @level_num
    progname = @progname if progname.nil?
    if message.nil?
      if block
        message = block.call
      else
        message = progname
        progname = @progname
      end
    end
    # A severity above UNKNOWN is ANY, as in CRuby
    label = SEV_LABEL[level_num] || "ANY"
    if formatter = @formatter
      entry = formatter.call(label, Time.now, progname, message).to_s.chomp
    else
      if message.nil?
        message = ''
      elsif !message.is_a?(String)
        message = message.inspect
      end
      message = "#{progname}: #{message}" if progname
      entry = "#{Time.now},#{Machine.uptime_formatted},#{label[0]},#{message.chomp}"
    end
    write_entry entry
    if @flush_level_num <= level_num
      flush
      if @trailing_lines > 0
        @trailing_active = true
        @trailing_counter = 0
      end
    elsif @trailing_active
      flush
      @trailing_counter += 1
      if @trailing_counter >= @trailing_lines
        @trailing_active = false
      end
    end
    true
  end

  def write_entry(entry)
    if @io != STDOUT
      @buffer << entry
      @buffer.shift if @buffer_max <= @buffer.size
    end
    STDOUT.puts entry
  end

  # The format of a line of CRuby's Logger, as a formatter:
  #   logger.formatter = Logger::Formatter.new
  class Formatter
    # A strftime format; nil is "%Y-%m-%dT%H:%M:%S.%6N"
    attr_accessor :datetime_format

    def call(severity, time, progname, msg)
      time_str = time.strftime(@datetime_format || "%Y-%m-%dT%H:%M:%S.%6N")
      sprintf("%s, [%s #%d] %5s -- %s: %s\n",
              severity.to_s[0], time_str, __pid, severity, progname.to_s, msg2str(msg))
    end

    private

    def msg2str(msg)
      if msg.is_a?(String)
        msg
      elsif msg.is_a?(Exception)
        backtrace = msg.respond_to?(:backtrace) ? msg.backtrace : nil
        "#{msg.message} (#{msg.class})\n#{backtrace ? backtrace.join("\n") : ''}"
      else
        msg.inspect
      end
    end

    # 0 where there is no Process
    def __pid
      Process.pid
    rescue NameError
      0
    end
  end
end
