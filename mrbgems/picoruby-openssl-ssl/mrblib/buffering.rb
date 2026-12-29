# The IO-like methods of an SSLSocket, over its sysread and syswrite
# (CRuby's OpenSSL::Buffering). What is written goes out at once: sync is
# always true, as it is for the sockets.
module OpenSSL
  module Buffering
    include Enumerable

    BLOCK_SIZE = 16 * 1024

    def sync = true

    def sync=(v)
      v
    end

    def read(size = nil, buf = nil)
      return __fill(buf, "") if size == 0
      __check_length(size) if size
      until @eof
        break if size && size <= @rbuffer.bytesize
        __fill_rbuffer
      end
      str = __take(size || @rbuffer.bytesize)
      __fill(buf, str)
      size && str.empty? ? nil : (buf || str)
    end

    def readpartial(maxlen, buf = nil)
      return __fill(buf, "") if maxlen == 0
      __check_length(maxlen)
      return sysread(maxlen, buf) if @rbuffer.empty?
      __fill(buf, __take(maxlen))
    end

    def read_nonblock(maxlen, buf = nil, exception: true)
      return __fill(buf, "") if maxlen == 0
      __check_length(maxlen)
      return __fill(buf, __take(maxlen)) unless @rbuffer.empty?
      r = __try_read(maxlen)
      return __would_block(r, exception) if r.is_a?(Symbol)
      if r.nil?
        return nil unless exception
        raise EOFError, "end of file reached"
      end
      __fill(buf, r)
    end

    # eol is a String, or nil for all that is left. There is no $/ in mruby.
    # An Integer alone is the limit. Once limit bytes are here, there is no
    # wait for more.
    def gets(eol = "\n", limit = nil, chomp: false)
      if eol.is_a?(Integer)
        raise TypeError, "the separator is an Integer" if limit
        limit = eol
        sep = "\n"
      else
        sep = eol
      end
      raise ArgumentError, "the separator is empty (there is no paragraph mode)" if sep && sep.empty?
      limit = nil if limit && limit < 0
      return "".b if limit == 0
      sep = sep.b if sep
      from = 0
      at = nil #: Integer?
      while true
        at = @rbuffer.byteindex(sep, from) if sep
        break if at || @eof
        break if limit && limit <= @rbuffer.bytesize
        # sep can start in what is here and end in what comes
        from = sep ? @rbuffer.bytesize - sep.bytesize + 1 : 0
        from = 0 if from < 0
        rbuffer = @rbuffer
        __fill_rbuffer
        # another task took from it, or put back, in the meantime
        from = 0 unless rbuffer.equal?(@rbuffer)
      end
      size = at && sep ? at + sep.bytesize : @rbuffer.bytesize
      if limit && limit < size
        size = limit
        at = nil # the line is cut before the end of sep
      end
      return nil if @rbuffer.empty?
      line = __take(size)
      line = line.chomp(sep) if chomp && at && sep
      line
    end

    def readline(eol = "\n", limit = nil, chomp: false)
      gets(eol, limit, chomp: chomp) || raise(EOFError, "end of file reached")
    end

    def readlines(eol = "\n", limit = nil, chomp: false)
      __check_line_limit(eol, limit)
      lines = [] #: Array[String]
      while line = gets(eol, limit, chomp: chomp)
        lines << line
      end
      lines
    end

    def each(eol = "\n", limit = nil, chomp: false)
      __check_line_limit(eol, limit)
      while line = gets(eol, limit, chomp: chomp)
        yield line
      end
      self
    end
    alias each_line each

    def getc
      read(1)
    end

    def readchar
      getc || raise(EOFError, "end of file reached")
    end

    def getbyte
      c = read(1)
      c ? c.getbyte(0) : nil
    end

    def readbyte
      getbyte || raise(EOFError, "end of file reached")
    end

    def each_byte
      while b = getbyte
        yield b
      end
    end

    def ungetc(c)
      @rbuffer = (c.is_a?(Integer) ? c.chr : c).b << @rbuffer
      nil
    end

    def eof?
      __fill_rbuffer if !@eof && @rbuffer.empty?
      @eof && @rbuffer.empty?
    end
    alias eof eof?

    def write(*strs)
      written = 0
      i = 0
      n = strs.size
      while i < n
        written += __write_all(strs[i].to_s)
        i += 1
      end
      written
    end

    def write_nonblock(str, exception: true)
      str = str.to_s
      return 0 if str.empty?
      return __would_block(:wait_writable, exception) if @writing
      r = __try_write(str, 0)
      r.is_a?(Symbol) ? __would_block(r, exception) : r
    end

    def <<(str)
      __write_all(str.to_s)
      self
    end

    # In one write, so that a line is not cut into records
    def puts(*args)
      s = "".b
      s << "\n" if args.empty?
      __puts_into(s, args)
      __write_all(s)
      nil
    end

    def print(*args)
      s = "".b
      i = 0
      n = args.size
      while i < n
        s << args[i].to_s.b
        i += 1
      end
      __write_all(s)
      nil
    end

    def printf(format, *args)
      __write_all(format % args)
      nil
    end

    def flush
      self
    end

    def close
      sysclose
    end

    private

    def __buffering_init
      @eof = false
      @rbuffer = "".b
      @writing = false
    end

    def __check_length(n)
      raise ArgumentError, "negative length #{n} given" if n < 0
    end

    # gets(0) is "" and never nil, so the lines would not end
    def __check_line_limit(eol, limit)
      raise ArgumentError, "invalid limit: 0" if limit == 0 || (limit.nil? && eol == 0)
    end

    def __fill_rbuffer
      # another task can take from @rbuffer while this one waits here
      data = sysread(BLOCK_SIZE)
      @rbuffer << data
    rescue EOFError
      @eof = true
    end

    def __take(size)
      rbuffer = @rbuffer
      total = rbuffer.bytesize
      if total <= size
        @rbuffer = "".b
        return rbuffer
      end
      @rbuffer = rbuffer.byteslice(size, total - size) || ""
      rbuffer.byteslice(0, size) || ""
    end

    # The library keeps the record of a write that has to wait, and takes
    # the next call as that write tried again. So a task that writes goes
    # first, and the others wait for it to end.
    def __begin_write
      sleep_ms 1 while @writing
      @writing = true
    end

    def __write_all(str)
      str = str.dup # another task can change it while this one waits
      size = str.bytesize
      __begin_write
      begin
        from = 0
        while from < size
          r = __try_write(str, from)
          if r.is_a?(Symbol)
            __wait(r)
          else
            from += r
          end
        end
      ensure
        @writing = false
      end
      size
    end

    def __puts_into(s, args)
      i = 0
      n = args.size
      while i < n
        a = args[i]
        if a.is_a?(Array)
          __puts_into(s, a)
        else
          s << a.to_s.b
          s << "\n" unless s.end_with?("\n")
        end
        i += 1
      end
    end
  end
end
