# Usage:
#  logger = RotateLogger.new(interval: 60, basename: 'APP', ext: 'LOG')
#  logger.info "message"

class RotateLogger
  def initialize(dir:, basename: '', ext: 'log', interval: 3600, keep_size: 30)
    @interval = interval
    @dir = dir
    @keep_size = keep_size
    @basename = basename
    @ext = ext
    @timestamp = Time.now.to_i
    @closed = false
    delete_old_logs
    open
  end

  def level=(val)
    @logger&.level = val
  end

  def flush_level=(val)
    @logger&.flush_level = val
  end

  def trailing_lines=(val)
    @logger&.trailing_lines = val
  end

  # Each rotates first. They are methods, not method_missing: mruby-io's
  # Kernel#warn, a private method, would take logger.warn
  def debug(progname = nil, &block)
    rotate
    @logger.debug(progname, &block)
  end

  def info(progname = nil, &block)
    rotate
    @logger.info(progname, &block)
  end

  def warn(progname = nil, &block)
    rotate
    @logger.warn(progname, &block)
  end

  def error(progname = nil, &block)
    rotate
    @logger.error(progname, &block)
  end

  def fatal(progname = nil, &block)
    rotate
    @logger.fatal(progname, &block)
  end

  def unknown(progname = nil, &block)
    rotate
    @logger.unknown(progname, &block)
  end

  def add(severity, message = nil, progname = nil, &block)
    rotate
    @logger.add(severity, message, progname, &block)
  end

  def log(severity, message = nil, progname = nil, &block)
    add(severity, message, progname, &block)
  end

  # These write nothing, so they do not rotate
  def debug?
    @logger.debug?
  end

  def info?
    @logger.info?
  end

  def warn?
    @logger.warn?
  end

  def error?
    @logger.error?
  end

  def fatal?
    @logger.fatal?
  end

  # No rotation here: it would leave an empty file. None after it either,
  # so a closed logger stays closed.
  def close
    @closed = true
    @logger.close
  end

  def flush
    rotate
    @logger.flush
  end

  private

  def open
    @logger = Logger.new(new_name)
  end

  def new_name
    t = Time.now
    fname = sprintf("%s%04d%02d%02d-%02d%02d%02d.%s",
                    @basename,
                    t.year, t.mon, t.mday, t.hour, t.min, t.sec,
                    @ext)
    "#{@dir}/#{fname}"
  end

  def rotate
    return if @closed || Time.now.to_i < @timestamp + @interval
    old = @logger
    old.close
    @timestamp = Time.now.to_i
    open
    # The new Logger has the default settings
    @logger.level = old.level
    @logger.flush_level = old.flush_level
    @logger.trailing_lines = old.trailing_lines
    delete_old_logs
  end

  def delete_old_logs
    return if @keep_size.nil? || @keep_size <= 0
    logs = [] #: Array[String]
    Dir.open(@dir) do |dir|
      while entry = dir.read
        if File.file?("#{@dir}/#{entry}")
          if (@basename.empty? || entry.start_with?(@basename)) && entry.end_with?(".#{@ext}")
            logs << entry
          end
        end
      end
    end
    logs.sort!
    delete_count = logs.size - @keep_size
    i = 0
    while i < delete_count
      File.unlink("#{@dir}/#{logs.shift}")
      i += 1
    end
  end
end
