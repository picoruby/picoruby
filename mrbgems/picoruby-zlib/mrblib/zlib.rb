# CRuby's zlib, over the gem's own deflate (src/zlib.c): the C does the
# checksums, the inflater (in one shot, or as far as the input goes) and
# one deflate block at a time; this file does everything with state: the
# zlib and gzip wrappers, the streams that buffer until a flush, the gzip
# file classes.
module Zlib
  VERSION = "3.3.0"
  ZLIB_VERSION = "1.2.12"

  MAX_WBITS = 15

  NO_COMPRESSION = 0
  BEST_SPEED = 1
  BEST_COMPRESSION = 9
  DEFAULT_COMPRESSION = -1

  NO_FLUSH = 0
  PARTIAL_FLUSH = 1
  SYNC_FLUSH = 2
  FULL_FLUSH = 3
  FINISH = 4
  BLOCK = 5

  DEF_MEM_LEVEL = 8
  MAX_MEM_LEVEL = 9

  DEFAULT_STRATEGY = 0
  FILTERED = 1
  HUFFMAN_ONLY = 2
  RLE = 3
  FIXED = 4

  BINARY = 0
  TEXT = 1
  ASCII = 1
  UNKNOWN = 2

  OS_MSDOS = 0
  OS_AMIGA = 1
  OS_VMS = 2
  OS_UNIX = 3
  OS_VMCMS = 4
  OS_ATARI = 5
  OS_OS2 = 6
  OS_MACOS = 7
  OS_ZSYSTEM = 8
  OS_CPM = 9
  OS_TOPS20 = 10
  OS_WIN32 = 11
  OS_QDOS = 12
  OS_RISCOS = 13
  OS_UNKNOWN = 255
  # The OS byte of every gzip header written here, whatever the host
  OS_CODE = OS_UNIX

  class Error < StandardError; end
  class StreamEnd < Error; end
  class NeedDict < Error; end
  class DataError < Error; end
  class StreamError < Error; end
  class MemError < Error; end
  class BufError < Error; end
  class VersionError < Error; end
  class InProgressError < Error; end

  class GzipFile
    class Error < Zlib::Error; end
    class NoFooter < Error; end
    class CRCError < Error; end
    class LengthError < Error; end
  end

  # The version of the format tables this follows; there is no libz
  def self.zlib_version
    ZLIB_VERSION
  end

  # The whole zlib stream in str, inflated
  def self.inflate(str)
    __inflate(str, MAX_WBITS)[0]
  end

  # The first gzip member in str, inflated and checked against its trailer
  def self.gunzip(str)
    data, _used, fault = __inflate(str, MAX_WBITS + 16)
    __raise_gzip_fault(fault)
    data
  end

  # The gzip trailer faults __inflate reports, as the exceptions CRuby raises
  def self.__raise_gzip_fault(fault)
    case fault
    when :crc then raise GzipFile::CRCError, "invalid compressed data -- crc error"
    when :length then raise GzipFile::LengthError, "invalid compressed data -- length error"
    when :nofooter then raise GzipFile::NoFooter, "footer is not found"
    end
    nil
  end

  # The zlib header of a level: CMF 0x78 (deflate, a 32K window) and FLG
  # with the level's FLEVEL bits and the check, as zlib writes them
  def self.__zlib_header(level)
    flg = if level == 0 || level == 1
            0x01
          elsif level >= 2 && level <= 5
            0x5e
          elsif level >= 7 && level <= 9
            0xda
          else
            0x9c
          end
    h = "\x78".b
    h << flg.chr
  end

  # A gzip header: magic, deflate, the flags of the fields given, mtime,
  # XFL as zlib sets it (4 for level 1, 2 for level 9), OS_CODE
  def self.__gzip_header(level, mtime, name, comment)
    flg = 0
    flg |= 8 if name
    flg |= 16 if comment
    xfl = level == 1 ? 4 : (level == 9 ? 2 : 0)
    h = "\x1f\x8b\x08".b
    h << flg.chr
    h << __le32(mtime)
    h << xfl.chr
    h << OS_CODE.chr
    if name
      h << name.b
      h << "\0"
    end
    if comment
      h << comment.b
      h << "\0"
    end
    h
  end

  def self.__be32(n)
    s = "".b
    s << ((n >> 24) & 0xff).chr
    s << ((n >> 16) & 0xff).chr
    s << ((n >> 8) & 0xff).chr
    s << (n & 0xff).chr
  end

  def self.__le32(n)
    s = "".b
    s << (n & 0xff).chr
    s << ((n >> 8) & 0xff).chr
    s << ((n >> 16) & 0xff).chr
    s << ((n >> 24) & 0xff).chr
  end

  # A level is -1 (the default, which is 6) or 0..9; zlib's deflateInit
  # refuses any other with a stream error
  def self.__check_level(level)
    raise StreamError, "stream error" unless level.is_a?(Integer) && -1 <= level && level <= 9
    nil
  end

  # str as one zlib stream: the header, one block, the adler32
  def self.deflate(str, level = DEFAULT_COMPRESSION)
    level = DEFAULT_COMPRESSION if level.nil?
    __check_level(level)
    out = __zlib_header(level)
    out << __deflate_block(str, level, true)
    out << __be32(adler32(str))
  end

  # str as one gzip member, with mtime 0 (CRuby writes the current time)
  def self.gzip(str, level: DEFAULT_COMPRESSION, strategy: nil)
    level = DEFAULT_COMPRESSION if level.nil?
    __check_level(level)
    out = __gzip_header(level, 0, nil, nil)
    out << __deflate_block(str, level, true)
    out << __le32(crc32(str))
    out << __le32(str.bytesize & 0xffffffff)
  end

  # What Deflate and Inflate share: the input waiting for the next block,
  # the counts, and whether the stream is finished or closed. The codec is
  # one block at a time (deflate) or one shot (inflate), so the input waits
  # here between calls.
  class ZStream
    PIECE_SIZE = 16384 # as in CRuby

    attr_reader :total_in, :total_out

    def initialize
      @in = "".b
      @rest = "".b
      @handing = false
      @total_in = 0
      @total_out = 0
      @finished = false
      @closed = false
    end

    # The bytes waiting for the next block
    def avail_in
      @in.bytesize
    end

    def avail_out
      0
    end

    def data_type
      Zlib::UNKNOWN
    end

    def finished?
      @finished
    end
    alias_method :stream_end?, :finished?

    def closed?
      @closed
    end
    alias_method :ended?, :closed?

    def close
      __check_not_handing
      @closed = true
      nil
    end
    alias_method :end, :close

    def flush_next_in
      "".b
    end

    def flush_next_out
      "".b
    end

    # The output of a call, after what a block before it left. A block gets
    # it in pieces of PIECE_SIZE bytes at most, none when there is no
    # output, and the answer is nil. With a buffer, the output or the piece
    # replaces what is in it.
    def __hand_out(out, buffer = nil)
      rest = @rest
      unless rest.empty?
        out = rest + out
        @rest = "".b
      end
      return buffer ? buffer.replace(out) : out unless block_given?
      buffer.replace("") if buffer
      size = out.bytesize
      i = 0
      @handing = true
      begin
        while i < size
          piece = out.byteslice(i, PIECE_SIZE).to_s
          piece = buffer.replace(piece) if buffer
          i += PIECE_SIZE
          yield piece
        end
      ensure
        # a block that breaks or raises leaves the rest to the next call
        @rest = out.byteslice(i, size - i).to_s if i < size
        @handing = false
      end
      nil
    end

    # Back to the state after new; the level and the window bits stay
    def reset
      __check_not_handing
      @in = "".b
      @rest = "".b
      @total_in = 0
      @total_out = 0
      @finished = false
      nil
    end

    def __check_ready
      raise Zlib::Error, "stream is not ready" if @closed
      __check_not_handing
    end

    # A call from inside the block of another one, or from another task while
    # that block runs, would lose or mix up the output still to come.
    def __check_not_handing
      raise Zlib::InProgressError, "zlib stream is in progress" if @handing
    end

    # window_bits as zlib's inflateInit2 and deflateInit2 take them: a
    # window of 8..15 bits, +16 for gzip, +32 for either kind (inflate only),
    # negative for raw deflate; inflate also takes 0, 16 and 32, the window
    # the header gives. Anything else is a StreamError, as zlib's.
    def __check_window_bits(wb, deflate)
      if wb < 0
        ok = -15 <= wb && wb <= -8
      else
        w = wb % 16
        flag = wb / 16
        ok = (8 <= w && w <= 15 && (flag <= 1 || (!deflate && flag == 2))) ||
             (!deflate && w == 0 && flag <= 2)
      end
      raise Zlib::StreamError, "stream error" unless ok
      nil
    end
  end

  # A deflate stream written block by block: the input waits until a flush
  # or the finish, which compresses everything waiting as one block. The
  # header goes out with the first block, the trailer with the final one,
  # and the checksum runs over the input as it comes.
  class Deflate < ZStream
    def self.deflate(str, level = Zlib::DEFAULT_COMPRESSION)
      Zlib.deflate(str, level)
    end

    def initialize(level = Zlib::DEFAULT_COMPRESSION, window_bits = Zlib::MAX_WBITS,
                   mem_level = Zlib::DEF_MEM_LEVEL, strategy = Zlib::DEFAULT_STRATEGY)
      super()
      lv = level.nil? ? Zlib::DEFAULT_COMPRESSION : level
      Zlib.__check_level(lv)
      @level = lv
      wb = window_bits.nil? ? Zlib::MAX_WBITS : window_bits
      __check_window_bits(wb, true)
      @window_bits = wb
      @header_written = false
      @synced = false
      @check = __initial_check
      @size = 0
    end

    # :raw, :zlib or :gzip, as the window bits say
    def __kind
      wb = @window_bits
      if wb < 0
        :raw
      elsif wb > 15
        :gzip
      else
        :zlib
      end
    end

    def __initial_check
      __kind == :gzip ? 0 : 1
    end

    # The running checksum of the input: adler32, or crc32 for gzip
    def adler
      @check
    end

    # With a block, the output goes to it and the answer is nil
    def deflate(str, flush = Zlib::NO_FLUSH, &block)
      __hand_out(__deflate(str, flush), &block)
    end

    def __deflate(str, flush)
      __check_ready
      raise Zlib::BufError, "buffer error" if @finished
      __feed(str)
      if flush == Zlib::FINISH
        __finish
      elsif flush == Zlib::NO_FLUSH || flush == Zlib::PARTIAL_FLUSH
        "".b
      else
        __emit(false)
      end
    end

    def <<(str)
      __deflate(str, Zlib::NO_FLUSH)
      self
    end

    def flush(flush = Zlib::SYNC_FLUSH, &block)
      __hand_out(__deflate("", flush), &block)
    end

    # The final block and the trailer; "" once finished
    def finish(&block)
      __hand_out(__finish, &block)
    end

    def __finish
      __check_ready
      return "".b if @finished
      out = __emit(true)
      @finished = true
      out
    end

    # The level of the blocks to come; the strategy is accepted and ignored
    def params(level, strategy)
      lv = level.nil? ? Zlib::DEFAULT_COMPRESSION : level
      Zlib.__check_level(lv)
      @level = lv
      nil
    end

    def set_dictionary(dict)
      raise NotImplementedError, "preset dictionaries are not supported"
    end

    def reset
      super
      @header_written = false
      @synced = false
      @check = __initial_check
      @size = 0
      nil
    end

    def __feed(str)
      s = str.to_s
      return if s.empty?
      @in << s
      @synced = false
      n = s.bytesize
      @total_in += n
      @size += n
      @check = __kind == :gzip ? Zlib.crc32(s, @check) : Zlib.adler32(s, @check)
      nil
    end

    # One block of what waits (the header before the first), and for the
    # final one the trailer. A flush with nothing new since the last one
    # writes nothing, as zlib's does; the first flush of a stream writes
    # its empty stored block.
    def __emit(final)
      kind = __kind
      level = @level
      out = "".b
      unless @header_written
        out << Zlib.__zlib_header(level) if kind == :zlib
        out << Zlib.__gzip_header(level, 0, nil, nil) if kind == :gzip
        @header_written = true
      end
      if final || !@synced || !@in.empty?
        out << Zlib.__deflate_block(@in, level, final)
        @in = "".b
      end
      @synced = !final
      if final
        if kind == :zlib
          out << Zlib.__be32(@check)
        elsif kind == :gzip
          out << Zlib.__le32(@check)
          out << Zlib.__le32(@size & 0xffffffff)
        end
      end
      @total_out += out.bytesize
      out
    end
  end

  # An inflate stream that takes its input in pieces: each call inflates as
  # far as the input goes, inside a block too, and answers the bytes, as
  # zlib's does. For the next call it keeps the input of the block under
  # way (whose header is read again), the bit to go on from inside it, and
  # the last 32 KB of output (the window), so a body read in chunks is
  # inflated once.
  class Inflate < ZStream
    attr_reader :unused

    def self.inflate(str)
      Zlib.inflate(str)
    end

    def initialize(window_bits = Zlib::MAX_WBITS)
      super()
      wb = window_bits.nil? ? Zlib::MAX_WBITS : window_bits
      __check_window_bits(wb, false)
      @window_bits = wb
      __start
    end

    # The adler32 of the output so far
    def adler
      @adler
    end

    # nil is finish: the rest, or BufError on a stream that has not ended.
    # With a block, the output goes to it and the answer is nil. The output,
    # or each piece of it, replaces what is in buffer, when there is one.
    def inflate(str = nil, buffer: nil, &block)
      __check_ready
      unless buffer.nil?
        # before any input is taken: the output would be lost
        raise TypeError, "buffer must be a String" unless buffer.is_a?(String)
        buffer << ""      # FrozenError when it is frozen
      end
      __hand_out(__inflate(str), buffer, &block)
    end

    def __inflate(str)
      __check_ready
      return __finish if str.nil?
      s = str.to_s
      if @finished
        # bytes after the end of the stream are kept, as CRuby leaves them
        __keep_unused(s) unless s.empty?
        return "".b
      end
      @in << s unless s.empty?
      __run(false)
    end

    def <<(str)
      __check_ready
      s = str.to_s
      return self if s.empty?
      if @finished
        __keep_unused(s)
      else
        @in << s
      end
      self
    end

    def finish(&block)
      __hand_out(__finish, &block)
    end

    def __finish
      __check_ready
      return "".b if @finished
      __run(true)
    end

    def sync(str)
      false
    end

    def sync_point?
      false
    end

    def set_dictionary(dict)
      raise NotImplementedError, "preset dictionaries are not supported"
    end

    def add_dictionary(dict)
      raise NotImplementedError, "preset dictionaries are not supported"
    end

    def reset
      super
      __start
      nil
    end

    # The state after new: before the header
    def __start
      @unused = nil
      @kind = nil
      @bit = 0
      @go = 0
      @window = "".b
      @done = false
      @adler = 1
      @crc = 0
      @size = 0
      nil
    end

    def __keep_unused(s)
      u = @unused
      @unused = u.nil? ? s.b : u + s
      nil
    end

    # Inflate what waits: the header once it is all there, then the blocks
    # as far as the input goes, then the trailer. An input that ends inside
    # the stream answers what came out, or raises BufError when must.
    def __run(must)
      out = "".b
      input = @in
      if @kind.nil?
        h = Zlib.__stream_header(input, @window_bits)
        if h.nil?
          raise Zlib::BufError, "buffer error" if must
          return out
        end
        @kind = h[0]
        off = h[1]
        @total_in += off
        input = @in = input.byteslice(off, input.bytesize - off).to_s
      end
      unless @done
        if input.empty?
          raise Zlib::BufError, "buffer error" if must
          return out
        end
        data, at, go, done = Zlib.__inflate_blocks(input, @bit, @go, @window)
        unless data.empty?
          out << data
          __count(data)
        end
        # the input before the block under way is done with; the block stays
        whole = at / 8
        @bit = at % 8
        @go = go > 0 ? go - whole * 8 : 0
        @total_in += whole
        input = @in = input.byteslice(whole, input.bytesize - whole).to_s
        unless done
          raise Zlib::BufError, "buffer error" if must
          return out
        end
        @done = true
        if @bit > 0                       # the trailer starts at the next byte
          @bit = 0
          @total_in += 1
          input = @in = input.byteslice(1, input.bytesize - 1).to_s
        end
      end
      __trailer(must)
      out
    end

    # Output: the totals, the checksums and the window
    def __count(data)
      size = data.bytesize
      @total_out += size
      @adler = Zlib.adler32(data, @adler)
      if @kind == :gzip
        @crc = Zlib.crc32(data, @crc)
        @size += size
      end
      w = @window + data
      wsize = w.bytesize
      @window = wsize > 32768 ? w.byteslice(wsize - 32768, 32768).to_s : w
      nil
    end

    # The 4 (zlib) or 8 (gzip) bytes after the final block, checked against
    # the output; the stream is finished once they are there and match
    def __trailer(must)
      input = @in
      kind = @kind
      need = kind == :zlib ? 4 : (kind == :gzip ? 8 : 0)
      if input.bytesize < need
        if must
          raise Zlib::GzipFile::NoFooter, "footer is not found" if kind == :gzip
          raise Zlib::BufError, "buffer error"
        end
        return nil
      end
      if kind == :zlib
        raise Zlib::DataError, "incorrect data check" unless __be32(input, 0) == @adler
      elsif kind == :gzip
        raise Zlib::GzipFile::CRCError, "invalid compressed data -- crc error" unless __le32(input, 0) == @crc
        raise Zlib::GzipFile::LengthError, "invalid compressed data -- length error" unless __le32(input, 4) == (@size & 0xffffffff)
      end
      @total_in += need
      @finished = true
      @in = "".b
      rest = input.byteslice(need, input.bytesize - need)
      __keep_unused(rest) unless rest.nil? || rest.empty?
      nil
    end

    def __be32(s, i)
      (s.getbyte(i).to_i << 24) | (s.getbyte(i + 1).to_i << 16) | (s.getbyte(i + 2).to_i << 8) | s.getbyte(i + 3).to_i
    end

    def __le32(s, i)
      s.getbyte(i).to_i | (s.getbyte(i + 1).to_i << 8) | (s.getbyte(i + 2).to_i << 16) | (s.getbyte(i + 3).to_i << 24)
    end
  end

  # What GzipWriter and GzipReader share: the io, the header fields, and
  # closing. The io is anything with read or write and, if it has one,
  # close: a File, a StringIO.
  class GzipFile
    attr_reader :orig_name, :comment, :os_code, :level
    attr_accessor :sync

    # new(*args), yielded and closed afterwards; the block's value. An io
    # that new refuses stays the caller's, as with CRuby's wrap
    def self.wrap(*args, &block)
      __wrap(false, *args, &block)
    end

    # wrap, closing the io when new refuses it if close_on_error: what open
    # does with the File it opened, as CRuby's does
    def self.__wrap(close_on_error, *args)
      begin
        gz = new(*args) # steep:ignore UnexpectedPositionalArgument
      rescue Exception => e
        io = args[0]
        io.close if close_on_error && io.respond_to?(:close)
        raise e
      end
      return gz unless block_given?
      result = nil
      begin
        result = yield gz
      ensure
        gz.close unless gz.closed?
      end
      result
    end

    def initialize(io, level)
      @io = io
      @level = level.nil? ? Zlib::DEFAULT_COMPRESSION : level
      @closed = false
      @sync = false
      @mtime = nil
      @orig_name = nil
      @comment = nil
      @os_code = Zlib::OS_CODE
    end

    def to_io
      @io
    end

    def closed?
      @closed
    end

    # The header's mtime as a Time; Time.at(0) when none
    def mtime
      t = @mtime
      Time.at(t.nil? ? 0 : t)
    end

    # finish, then close the io if it can be; the io
    def close
      __check_open
      finish
      io = @io
      io.close if io.respond_to?(:close)
      @closed = true
      io
    end

    def __check_open
      raise Zlib::GzipFile::Error, "closed gzip stream" if @closed
    end
  end

  # Writes a gzip member to an io: the header with the first output, a
  # block per flush, the final block and the trailer at finish or close
  class GzipWriter < GzipFile
    # "w", not "wb": PicoRuby's filesystems know no binary flag, and the
    # host's File writes the bytes as they are either way
    def self.open(path, level = nil, strategy = nil, &block)
      __wrap(true, File.open(path.to_s, "w"), level, strategy, &block)
    end

    def initialize(io, level = nil, strategy = nil)
      super(io, level)
      Zlib.__check_level(@level)
      @in = "".b
      @crc = 0
      @size = 0
      @pos = 0
      @header_written = false
      @finished = false
    end

    # The crc32 of what was written so far
    def crc
      @crc
    end

    def mtime=(time)
      __check_header_unwritten
      @mtime = time.to_i
    end

    def orig_name=(name)
      __check_header_unwritten
      @orig_name = name.to_s
    end

    def comment=(comment)
      __check_header_unwritten
      @comment = comment.to_s
    end

    # The bytes taken
    def write(*strs)
      __check_writable
      total = 0
      i = 0
      n = strs.size
      buf = @in
      crc = @crc
      while i < n
        s = strs[i].to_s
        buf << s
        total += s.bytesize
        crc = Zlib.crc32(s, crc)
        i += 1
      end
      @crc = crc
      @size += total
      @pos += total
      total
    end

    def <<(str)
      write(str)
      self
    end

    def print(*args)
      write(*args)
      nil
    end

    # Each argument on a line of its own; an Array's elements each on
    # theirs, as CRuby's puts
    def puts(*args)
      if args.empty?
        write("\n")
        return nil
      end
      i = 0
      n = args.size
      while i < n
        a = args[i]
        if a.is_a?(Array)
          puts(*a) unless a.empty?
        else
          s = a.to_s
          write(s[-1] == "\n" ? s : s + "\n")
        end
        i += 1
      end
      nil
    end

    def putc(c)
      write(c.is_a?(Integer) ? (c & 0xff).chr : c.to_s[0].to_s)
      c
    end

    def printf(fmt, *args)
      write(format(fmt, *args))
      nil
    end

    # The bytes written in so far
    def pos
      __check_open
      @pos
    end
    alias_method :tell, :pos

    # Writes the header if not yet and a block of what waits; self
    def flush(flush = Zlib::SYNC_FLUSH)
      __check_writable
      return self if flush == Zlib::NO_FLUSH
      __write_header
      @io.write(Zlib.__deflate_block(@in, @level, false))
      @in = "".b
      self
    end

    # The final block and the trailer; the io stays open
    def finish
      __check_open
      io = @io
      return io if @finished
      __write_header
      out = Zlib.__deflate_block(@in, @level, true)
      out << Zlib.__le32(@crc)
      out << Zlib.__le32(@size & 0xffffffff)
      io.write(out)
      @in = "".b
      @finished = true
      io
    end

    # A finished writer is closed to writes, as CRuby's, if its io stays open
    def __check_writable
      raise Zlib::GzipFile::Error, "closed gzip stream" if @closed || @finished
    end

    def __check_header_unwritten
      raise Zlib::GzipFile::Error, "header is already written" if @header_written
    end

    # The header, with the current time as mtime unless one was set
    def __write_header
      return if @header_written
      mt = @mtime
      if mt.nil?
        mt = Time.now.to_i
        @mtime = mt
      end
      @io.write(Zlib.__gzip_header(@level, mt, @orig_name, @comment))
      @header_written = true
      nil
    end
  end

  # Reads one gzip member from an io: the whole io at construction, the
  # header parsed here, the data inflated once; the trailer check waits
  # for finish or close, as CRuby's does
  class GzipReader < GzipFile
    attr_accessor :lineno
    attr_reader :unused

    def self.open(path, **opts, &block)
      __wrap(true, File.open(path.to_s, "r"), &block)
    end

    def initialize(io, **opts)
      super(io, nil)
      bytes = io.read.to_s.b
      __parse_header(bytes)
      begin
        data, used, fault = Zlib.__inflate(bytes, Zlib::MAX_WBITS + 16)
      rescue Zlib::BufError
        raise Zlib::GzipFile::Error, "unexpected end of file"
      end
      @data = data
      @fault = fault
      rest = bytes.byteslice(used, bytes.bytesize - used)
      @unused = rest.nil? || rest.empty? ? nil : rest
      @pos = 0
      @lineno = 0
      @crc = 0
      @finished = false
    end

    # 0 until a read reached the end; the crc32 of the data then
    def crc
      @crc
    end

    def external_encoding
      Encoding::UTF_8
    end

    def read(len = nil, outbuf = nil)
      __check_open
      d = @data
      size = d.bytesize
      pos = @pos
      if len.nil?
        out = d.byteslice(pos, size - pos) || "".b
        @pos = size
      else
        raise ArgumentError, "negative length #{len} given" if len < 0
        if len == 0
          out = "".b
        elsif pos >= size
          return nil
        else
          out = d.byteslice(pos, len) #: String
          @pos = pos + out.bytesize
        end
      end
      __note_end
      unless outbuf.nil?
        outbuf.replace(out)
        out = outbuf
      end
      len.nil? ? __utf8(out) : __binary(out)
    end

    # What read without a length, gets and getc answer is UTF-8, as CRuby's
    # (the external encoding); read with a length and readpartial answer
    # bytes, as CRuby's. The data and its positions stay bytes
    def __utf8(s)
      s.force_encoding("UTF-8") if s.respond_to?(:force_encoding)
      s
    end

    def __binary(s)
      s.force_encoding("ASCII-8BIT") if s.respond_to?(:force_encoding)
      s
    end

    # Where the UTF-8 character holding the byte before stop ends, when stop
    # cuts inside a valid one that the data holds whole; stop itself
    # otherwise. As CRuby's gzreader_charboundary, which completes the
    # character a limit cut into and leaves an invalid sequence cut as it is.
    # The character starts at from or later
    def __char_end(d, from, stop, size)
      head = stop - 1
      while from < head && stop - 4 < head && (d.getbyte(head) & 0xc0) == 0x80
        head -= 1
      end
      b = d.getbyte(head) || 0 # both bytes are inside the data
      len = b < 0xc2 ? 1 : b < 0xe0 ? 2 : b < 0xf0 ? 3 : b < 0xf5 ? 4 : 1
      fin = head + len
      return stop if fin <= stop || size < fin
      c = d.getbyte(head + 1) || 0
      return stop if (c & 0xc0) != 0x80
      return stop if (b == 0xe0 && c < 0xa0) || (b == 0xed && 0x9f < c) || (b == 0xf0 && c < 0x90) || (b == 0xf4 && 0x8f < c)
      i = head + 2
      while i < fin
        return stop if (d.getbyte(i) & 0xc0) != 0x80
        i += 1
      end
      fin
    end

    def readpartial(len, outbuf = nil)
      __check_open
      raise EOFError, "end of file reached" if @pos >= @data.bytesize
      read(len, outbuf)
    end

    # One UTF-8 character, or one byte of an invalid sequence, as CRuby's;
    # nil at the end
    def getc
      __check_open
      d = @data
      size = d.bytesize
      pos = @pos
      return nil if pos >= size
      stop = __char_end(d, pos, pos + 1, size)
      @pos = stop
      __note_end
      __utf8(d.byteslice(pos, stop - pos).to_s)
    end

    def readchar
      c = getc
      raise EOFError, "end of file reached" if c.nil?
      c
    end

    def getbyte
      __check_open
      d = @data
      pos = @pos
      return nil if pos >= d.bytesize
      @pos = pos + 1
      __note_end
      d.getbyte(pos)
    end

    def readbyte
      b = getbyte
      raise EOFError, "end of file reached" if b.nil?
      b
    end

    # Pushes bytes back before the position
    def ungetc(c)
      __check_open
      s = c.is_a?(Integer) ? (c & 0xff).chr : c.to_s
      d = @data
      pos = @pos
      @data = (d.byteslice(0, pos) || "".b) + s + (d.byteslice(pos, d.bytesize - pos) || "".b)
      nil
    end
    alias_method :ungetbyte, :ungetc

    # The next line, separator included; nil at the end. As IO#gets: a nil
    # sep reads the rest, "" a paragraph (up to a blank line, the blank
    # lines after what was read skipped), an Integer alone is the limit,
    # and a limit cuts the line at that many bytes (0 answers "")
    def gets(sep = "\n", limit = nil)
      __check_open
      if sep.is_a?(Integer)
        limit = sep
        sep = "\n"
      elsif !sep.nil? && !sep.is_a?(String)
        raise TypeError, "no implicit conversion of #{sep.class} into String"
      end
      d = @data
      size = d.bytesize
      pos = @pos
      return nil if pos >= size
      return "" if limit == 0
      paragraph = sep == ""
      if paragraph
        while pos < size && d.getbyte(pos) == 10
          pos += 1
        end
        if pos >= size
          @pos = pos
          __note_end
          return nil
        end
        sep = "\n\n"
      end
      if sep.nil?
        stop = size
      else
        idx = d.index(sep, pos)
        stop = idx.nil? ? size : idx + sep.bytesize
      end
      if limit && 0 < limit && pos + limit < stop
        stop = __char_end(d, pos, pos + limit, size)
      end
      line = d.byteslice(pos, stop - pos).to_s
      if paragraph
        while stop < size && d.getbyte(stop) == 10
          stop += 1
        end
      end
      @pos = stop
      @lineno += 1
      __note_end
      __utf8(line)
    end

    def readline(sep = "\n", limit = nil)
      l = gets(sep, limit)
      raise EOFError, "end of file reached" if l.nil?
      l
    end

    def readlines(sep = "\n", limit = nil)
      lines = [] #: Array[String]
      while (l = gets(sep, limit))
        lines << l
      end
      lines
    end

    # Tests, not library code, iterate with blocks; these take the caller's
    def each_line(sep = "\n", limit = nil)
      while (l = gets(sep, limit))
        yield l
      end
      self
    end
    alias_method :each, :each_line

    def each_byte
      while (b = getbyte)
        yield b
      end
      self
    end

    def each_char
      while (c = getc)
        yield c
      end
      self
    end

    def eof?
      @pos >= @data.bytesize
    end
    alias_method :eof, :eof?

    def rewind
      __check_open
      @pos = 0
      @lineno = 0
      0
    end

    def pos
      @pos
    end
    alias_method :tell, :pos

    # Raises the trailer's fault, if any, once the data has been read to its
    # end (CRuby checks the trailer when its inflater ends, not before); the
    # io
    def finish
      __check_open
      Zlib.__raise_gzip_fault(@fault) if @pos >= @data.bytesize
      @finished = true
      @io
    end

    def __note_end
      @crc = Zlib.crc32(@data) if @pos >= @data.bytesize && @crc == 0
      nil
    end

    # The fields of the header: mtime, XFL as the level, OS, name, comment
    def __parse_header(bytes)
      if bytes.bytesize < 10 || bytes.getbyte(0) != 0x1f || bytes.getbyte(1) != 0x8b || bytes.getbyte(2) != 8
        raise Zlib::GzipFile::Error, "not in gzip format"
      end
      flg = bytes.getbyte(3)
      b4 = bytes.getbyte(4) #: Integer
      b5 = bytes.getbyte(5) #: Integer
      b6 = bytes.getbyte(6) #: Integer
      b7 = bytes.getbyte(7) #: Integer
      @mtime = b4 | (b5 << 8) | (b6 << 16) | (b7 << 24)
      xfl = bytes.getbyte(8)
      @level = xfl == 4 ? 1 : (xfl == 2 ? 9 : Zlib::DEFAULT_COMPRESSION)
      @os_code = bytes.getbyte(9)
      i = 10
      if flg & 4 != 0
        xlen = (bytes.getbyte(i) || 0) | ((bytes.getbyte(i + 1) || 0) << 8)
        i += 2 + xlen
      end
      if flg & 8 != 0
        j = bytes.index("\0", i)
        raise Zlib::GzipFile::Error, "unexpected end of file" if j.nil?
        @orig_name = bytes.byteslice(i, j - i)
        i = j + 1
      end
      if flg & 16 != 0
        j = bytes.index("\0", i)
        raise Zlib::GzipFile::Error, "unexpected end of file" if j.nil?
        @comment = bytes.byteslice(i, j - i)
        i = j + 1
      end
      nil
    end
  end
end
