#
# Note:
#   mruby/c does not distinguish between singleton methods and class methods.
#   So, we need to use `STDOUT.print` instead of `print` in the IO class.
#

require 'env'

class IO
  # The console's read_nonblock (C: raw mode for the call, Ctrl-C raises
  # Interrupt, Ctrl-Z SignalException; nil when nothing was typed). STDIN
  # is extended with it where IO is a stream class whose own read_nonblock
  # reads the stream (POSIX, mruby-io); the embedded IO class has it as
  # IO#read_nonblock itself. exception: is taken and makes no difference.
  module ConsoleRead
    def read_nonblock(maxlen, outbuf = nil, exception: true)
      outbuf ? __console_read_nonblock(maxlen, outbuf) : __console_read_nonblock(maxlen)
    end
  end

  # opts takes CRuby's keywords (min:, time:, intr:) and ignores them.
  # The terminal comes back even when the block raises, and the
  # exception goes on to the caller.
  def raw(opts = nil, &block)
    raw!
    begin
      block.call(self)
    ensure
      _restore_termios
    end
  end

  def cooked(&block)
    cooked!
    begin
      block.call(self)
    ensure
      _restore_termios
    end
  end

  def getch
    while true
      begin
        c = STDIN.read_nonblock(1)
      rescue Interrupt
        return "\x03"
      end
      if c.nil?
        sleep_ms 1
        next
      end
      # @type var c: String
      return c
    end
    "" # unreachable. Just for steep
  end

  def self.get_cursor_position
    return [0, 0] if ENV['TERM'] == "dumb"
    row, col = 0, 0
    STDIN.read_nonblock(100) # discard buffer
    STDOUT.raw do
      STDOUT.print "\e[6n"
      timeout = 500
      while timeout > 0
        c = STDIN.read_nonblock(1)&.getbyte(0) || 0
        if 0x30 <= c && c <= 0x39 # "0".."9"
          row = row * 10 + c - 0x30
        elsif c == 0x3B # ";"
          break
        elsif c == 0
          sleep_ms 1
          timeout -= 1
        end
      end
      while timeout > 0
        c = STDIN.read_nonblock(1)&.getbyte(0) || 0
        # @type var c: Integer
        if 0x30 <= c && c <= 0x39
          col = col * 10 + c - 0x30
        elsif c == 0x52 # "R"
          break
        elsif c != 0
          break
        else
          sleep_ms 1
          timeout -= 1
        end
      end
    end
    if row == 0 || col == 0
      [24, 80] # default size
    else
      [row.to_i, col.to_i]
    end
  end

  def self.clear_screen
    STDOUT.print "\e[2J\e[1;1H"
  end

  def self.wait_terminal(timeout: 65535)
    res = ""
    STDIN.read_nonblock(100) # clear buffer
    STDOUT.print "\e[5n" # CSI DSR 5 to request terminal status report
    limit = (timeout * 1000).to_i
    i = 0
    while i < limit
      res << STDIN.read_nonblock(1).to_s
      break i if 3 < res.length
      sleep_ms 1
      i += 1
    end
    ENV['TERM'] = res.start_with?("\e[0n") ? "ansi" : "dumb" #: String
  end
end
