# The expected values are CRuby's zlib (3.3.0 over zlib 1.2.12)
class ZlibTest < Picotest::Test
  # A String with read/write/close, where CRuby's tests would use a StringIO
  class MemIO
    attr_reader :string

    def initialize(s = "")
      @string = s.dup
      @pos = 0
      @closed = false
    end

    def read(n = nil)
      s = @string
      if n.nil?
        out = s.byteslice(@pos, s.bytesize - @pos) || ""
        @pos = s.bytesize
        return out
      end
      return nil if @pos >= s.bytesize
      out = s.byteslice(@pos, n)
      @pos += out.bytesize
      out
    end

    def write(s)
      s = s.to_s
      @string << s
      s.bytesize
    end

    def close
      @closed = true
      nil
    end

    def closed?
      @closed
    end
  end

  def hex(s)
    out = ""
    i = 0
    n = s.bytesize
    while i < n
      out << format("%02x", s.getbyte(i))
      i += 1
    end
    out
  end

  def unhex(h)
    out = "".b
    i = 0
    n = h.size
    while i < n
      out << h[i, 2].to_i(16).chr
      i += 2
    end
    out
  end

  def test_require_name
    assert_false require("zlib")
  end

  def test_crc32
    assert_equal 0, Zlib.crc32
    assert_equal 0, Zlib.crc32(nil)
    assert_equal 5, Zlib.crc32("", 5)
    assert_equal 891568578, Zlib.crc32("abc")
    assert_equal 3904355907, Zlib.crc32("a")          # above 2**31: a Bignum on int32
    assert_equal 891568578, Zlib.crc32("bc", Zlib.crc32("a"))
    assert_equal 1182717079, Zlib.crc32("a" * 10000)
    assert_equal 0, Zlib.crc32(nil, 5)                # nil answers the initial value, whatever is given
    assert_equal 3310005809, Zlib.crc32("a", -1)      # a start past 32 bits is taken modulo 2**32
    assert_equal 3310005809, Zlib.crc32("a", 0xffffffff)
    assert_equal 3904355907, Zlib.crc32("a", 2**32)
  end

  def test_adler32
    assert_equal 1, Zlib.adler32
    assert_equal 1, Zlib.adler32(nil)
    assert_equal 38600999, Zlib.adler32("abc")
    assert_equal 6422626, Zlib.adler32("a")
    assert_equal 38600999, Zlib.adler32("bc", Zlib.adler32("a"))
    assert_equal 2679885283, Zlib.adler32("a" * 10000)  # past one 5552-byte chunk
    assert_equal 1, Zlib.adler32(nil, 5)
    assert_equal 8192111, Zlib.adler32("a", -1)
  end

  def test_crc_table
    t = Zlib.crc_table
    assert_equal 256, t.size
    assert_equal 0, t[0]
    assert_equal 1996959894, t[1]
    assert_equal 755167117, t[255]
  end

  def test_constants_and_errors
    assert_equal 15, Zlib::MAX_WBITS
    assert_equal(-1, Zlib::DEFAULT_COMPRESSION)
    assert_equal 4, Zlib::FINISH
    assert_equal 3, Zlib::OS_CODE
    assert_equal "1.2.12", Zlib.zlib_version
    assert_true Zlib::DataError.new.is_a?(Zlib::Error)
    assert_true Zlib::GzipFile::CRCError.new.is_a?(Zlib::GzipFile::Error)
    assert_true Zlib::GzipFile::Error.new.is_a?(Zlib::Error)
    assert_true Zlib::GzipFile.is_a?(Class)
  end

  HELLO_Z = "789ccb48cdc9c90700062c0215"               # Zlib.deflate("hello"): one fixed block
  HELLO_STORED = "7801010500faff68656c6c6f062c0215"    # Zlib::Deflate.deflate("hello", 0): a stored block
  HELLO_RAW = "cb48cdc9c90700"
  HELLO_GZ = "1f8b0800000000000003cb48cdc9c9070086a6103605000000"
  TEXT = ("the quick brown fox jumps over the lazy dog. " * 6) + ("0123456789" * 4)   # 310 bytes
  TEXT_Z9 = "78da2bc94855282ccd4cce56482aca2fcf5348cbaf50c82acd2d2856c82f4b2d5228014ae72456552aa4e4a7eb8179c35ab181a191b189a999b985257e1600e26869df"
  # FEXTRA "EXTR", FNAME "name.txt", FCOMMENT "a comment", mtime 1700000000
  GZ_FLAGS = "1f8b081c00f1536500030400455854526e616d652e747874006120636f6d6d656e7400cb48cdc9c9070086a6103605000000"
  # the same with FHCRC, the low 16 bits of the crc32 of the header before
  # it (CRuby refuses this flag; RFC 1952 allows it)
  GZ_FLAGS_HCRC = "1f8b081e00f1536500030400455854526e616d652e747874006120636f6d6d656e74000b6dcb48cdc9c9070086a6103605000000"
  TOO_FAR = "0302"   # a fixed block whose first symbol is a match of distance 1, with nothing before it

  def test_inflate
    assert_equal "hello", Zlib.inflate(unhex(HELLO_Z))
    assert_equal "hello", Zlib.inflate(unhex(HELLO_STORED))
    assert_equal TEXT, Zlib.inflate(unhex(TEXT_Z9))        # a block with matches
    assert_equal "", Zlib.inflate(unhex("789c030000000001"))
    assert_equal "ASCII-8BIT", Zlib.inflate(unhex(HELLO_Z)).encoding.to_s
    assert_equal "hello", Zlib::Inflate.inflate(unhex(HELLO_Z))
  end

  def test_inflate_raw_and_auto
    assert_equal ["hello", 7, nil], Zlib.__inflate(unhex(HELLO_RAW), -15)
    assert_equal ["hello", 13, nil], Zlib.__inflate(unhex(HELLO_Z), 47)
    assert_equal ["hello", 25, nil], Zlib.__inflate(unhex(HELLO_GZ), 47)
    assert_equal ["hello", 13, nil], Zlib.__inflate(unhex(HELLO_Z) + "XYZ", 15)   # bytes after the stream
  end

  def test_gunzip
    assert_equal "hello", Zlib.gunzip(unhex(HELLO_GZ))
    assert_equal "hello", Zlib.gunzip(unhex(GZ_FLAGS))
    assert_equal "hello", Zlib.gunzip(unhex(GZ_FLAGS_HCRC))
    assert_equal "", Zlib.gunzip(unhex("1f8b080000000000000303000000000000000000"))
    assert_equal "hello", Zlib.gunzip(unhex(HELLO_GZ) * 2)   # the first member
  end

  # window_bits as zlib takes them: 8..15 (or 0) a zlib stream, +16 gzip,
  # +32 either, negative raw; anything else is a StreamError at new
  def test_inflate_window_bits
    g = Zlib.gzip("hello")
    z = Zlib.deflate("hello")
    assert_equal("hello", Zlib::Inflate.new(16).inflate(g))
    assert_equal("hello", Zlib::Inflate.new(32).inflate(g))
    assert_equal("hello", Zlib::Inflate.new(0).inflate(z))
    assert_equal("hello", Zlib::Inflate.new(24).inflate(g))
    assert_equal("hello", Zlib::Inflate.new(47).inflate(g))
    assert_raise(Zlib::StreamError, "stream error") { Zlib::Inflate.new(17) }
    assert_raise(Zlib::StreamError, "stream error") { Zlib::Inflate.new(23) }
    assert_raise(Zlib::StreamError, "stream error") { Zlib::Inflate.new(7) }
    assert_raise(Zlib::StreamError, "stream error") { Zlib::Inflate.new(48) }
    assert_raise(Zlib::StreamError, "stream error") { Zlib::Inflate.new(-16) }
    # a gzip-only inflater on other bytes, as zlib's: one byte waits, two tell
    assert_equal("", Zlib::Inflate.new(31).inflate("x"))
    assert_raise(Zlib::DataError, "incorrect header check") { Zlib::Inflate.new(31).inflate("abcdefghijkl") }
    assert_raise(Zlib::DataError, "incorrect header check") { Zlib::Inflate.new(16).inflate(z) }
  end

  def test_inflate_refuses_a_window_past_32k
    # CINFO 8 in CMF, with FLG making the pair a multiple of 31
    bad = Zlib.deflate("hello")
    bad.setbyte(0, 0x88)
    bad.setbyte(1, 0x1c)
    assert_raise(Zlib::DataError, "invalid window size") { Zlib::Inflate.inflate(bad) }
  end

  def test_deflate_window_bits
    assert_equal("hello", Zlib::Inflate.inflate(Zlib::Deflate.new(6, 15).deflate("hello", Zlib::FINISH)))
    assert_raise(Zlib::StreamError, "stream error") { Zlib::Deflate.new(6, 17) }
    assert_raise(Zlib::StreamError, "stream error") { Zlib::Deflate.new(6, 0) }
    assert_raise(Zlib::StreamError, "stream error") { Zlib::Deflate.new(6, 16) }
  end

  # A chunked caller gets each block as it completes, and the inflater
  # does not start over per chunk
  def test_inflate_in_chunks_answers_completed_blocks
    d = Zlib::Deflate.new
    z = d.deflate("a" * 3000, Zlib::SYNC_FLUSH) + d.deflate("b" * 3000, Zlib::FINISH)
    i = Zlib::Inflate.new
    outs = []
    pos = 0
    while pos < z.bytesize
      outs << i.inflate(z.byteslice(pos, 16))
      pos += 16
    end
    assert_equal("a" * 3000 + "b" * 3000, outs.join)
    assert_true(outs[0, outs.size - 1].join.bytesize > 0)
    assert_true(i.finished?)
    assert_equal(z.bytesize, i.total_in)
    assert_equal(6000, i.total_out)
  end

  # Inside a block too: a block the input ends in gives the bytes it has so
  # far, and the next call goes on from where it stopped, not from the
  # block's start (a dynamic block's header is read again each time)
  def test_inflate_resumes_inside_a_block
    [Zlib.deflate(TEXT), Zlib.deflate(TEXT, 0), unhex(TEXT_Z9)].each do |z|
      i = Zlib::Inflate.new
      outs = []
      pos = 0
      while pos < z.bytesize
        outs << i.inflate(z.byteslice(pos, 5))
        pos += 5
      end
      assert_equal TEXT, outs.join
      assert_true outs.count { |o| !o.empty? } > 2
      assert_true i.finished?
      assert_equal z.bytesize, i.total_in
    end
    i = Zlib::Inflate.new
    assert_equal TEXT, Zlib.deflate(TEXT).each_char.map { |c| i.inflate(c) }.join
    assert_raise(ArgumentError) { Zlib.__inflate_blocks("", 8, 0, "") }
    assert_raise(ArgumentError) { Zlib.__inflate_blocks("", 0, -1, "") }
  end

  def test_inflate_gzip_in_small_chunks
    text = ("0123456789" * 2000).b
    g = Zlib.gzip(text) + "tail"
    i = Zlib::Inflate.new(Zlib::MAX_WBITS + 16)
    out = "".b
    pos = 0
    while pos < g.bytesize
      out << i.inflate(g.byteslice(pos, 7))
      pos += 7
    end
    assert_equal(text, out)
    assert_true(i.finished?)
    assert_equal(g.bytesize - 4, i.total_in)
    assert_equal("tail", i.unused)
    assert_equal("", i.finish)
  end

  def test_inflate_errors
    assert_raise(Zlib::BufError, "buffer error") { Zlib.inflate("") }
    assert_raise(Zlib::BufError, "buffer error") { Zlib.inflate(unhex("789ccb48cd")) }
    assert_raise(Zlib::DataError, "incorrect header check") { Zlib.inflate("nope") }
    assert_raise(Zlib::DataError, "incorrect data check") { Zlib.inflate(unhex("789ccb48cdc9c90700062c0200")) }
    assert_raise(Zlib::DataError, "invalid block type") { Zlib.__inflate(unhex("07"), -15) }   # BFINAL 1, BTYPE 11
    assert_raise(Zlib::DataError, "invalid distance too far back") { Zlib.__inflate(unhex(TOO_FAR), -15) }
    assert_raise(Zlib::GzipFile::Error, "not in gzip format") { Zlib.gunzip("nope") }
    assert_raise(Zlib::GzipFile::Error, "not in gzip format") { Zlib.gunzip("") }
    gz = unhex(HELLO_GZ)
    bad_crc = gz.dup
    bad_crc.setbyte(17, bad_crc.getbyte(17) ^ 1)
    assert_raise(Zlib::GzipFile::CRCError, "invalid compressed data -- crc error") { Zlib.gunzip(bad_crc) }
    bad_len = gz.dup
    bad_len.setbyte(24, 1)
    assert_raise(Zlib::GzipFile::LengthError, "invalid compressed data -- length error") { Zlib.gunzip(bad_len) }
    assert_raise(Zlib::GzipFile::NoFooter, "footer is not found") { Zlib.gunzip(gz.byteslice(0, 17)) }
    assert_equal ["hello", 25, :crc], Zlib.__inflate(bad_crc, 31)   # reported, not raised: for GzipReader
    assert_equal ["hello", 25, :length], Zlib.__inflate(bad_len, 31)
    assert_equal ["hello", 17, :nofooter], Zlib.__inflate(gz.byteslice(0, 17), 31)
    # the header's flags: reserved bits, and FHCRC checked
    flags = gz.dup
    flags.setbyte(3, 0x40)
    assert_raise(Zlib::GzipFile::Error, "unknown flags 0x40") { Zlib.gunzip(flags) }
    assert_raise(Zlib::DataError, "unknown header flags set") { Zlib::Inflate.new(31).inflate(flags) }
    flags.setbyte(3, 0x20)
    assert_raise(Zlib::GzipFile::Error, "encrypted gzip file is not supported") { Zlib.gunzip(flags) }
    assert_raise(Zlib::DataError, "unknown header flags set") { Zlib::Inflate.new(47).inflate(flags) }
    assert_equal "hello", Zlib.gunzip(unhex(GZ_FLAGS_HCRC))
    hcrc = unhex(GZ_FLAGS_HCRC)
    hcrc.setbyte(35, hcrc.getbyte(35) ^ 1)
    assert_raise(Zlib::DataError, "header crc mismatch") { Zlib.gunzip(hcrc) }
    assert_raise(Zlib::DataError, "header crc mismatch") { Zlib::Inflate.new(31).inflate(hcrc) }
    # an incomplete code set with more than one code, which zlib refuses:
    # a dynamic block whose literal/length code has two codes of two bits
    assert_raise(Zlib::DataError, "invalid literal/lengths set") { Zlib.__inflate(incomplete_lengths_block, -15) }
  end

  # A bit writer, low-order first as deflate packs them, and the block
  # above: BFINAL 1, BTYPE 10, HLIT 0 (257 codes), HDIST 0 (1), HCLEN 15
  # (19 code-length code lengths), a complete code-length code (symbol 0 in
  # one bit, 2 and 18 in two), then lengths of 2 for the literal 97 and the
  # end-of-block code 256 alone and zeros elsewhere
  def incomplete_lengths_block
    bits = []
    put = lambda { |v, n| i = 0; while i < n; bits << ((v >> i) & 1); i += 1; end }
    code = lambda { |c, n| i = n - 1; while i >= 0; bits << ((c >> i) & 1); i -= 1; end }   # a Huffman code goes out MSB first
    put.call(1, 1); put.call(2, 2)
    put.call(0, 5); put.call(0, 5); put.call(15, 4)
    [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15].each { |sym| put.call(sym == 0 ? 1 : (sym == 2 || sym == 18 ? 2 : 0), 3) }
    code.call(0b11, 2); put.call(97 - 11, 7)        # 18: 97 zeros
    code.call(0b10, 2)                               # 2: the literal 97
    code.call(0b11, 2); put.call(138 - 11, 7)       # 18: 138 zeros
    code.call(0b11, 2); put.call(20 - 11, 7)        # 18: 20 zeros (98..255)
    code.call(0b10, 2)                               # 2: the end-of-block code
    code.call(0b0, 1)                                # 0: the one distance code has no length
    out = "".b
    i = 0
    while i < bits.size
      byte = 0
      j = 0
      while j < 8 && i + j < bits.size
        byte |= bits[i + j] << j
        j += 1
      end
      out << byte.chr
      i += 8
    end
    out
  end

  def test_deflate_block
    assert_equal "cb48cdc9c90700", hex(Zlib.__deflate_block("hello", -1, true))      # literals only: zlib's own bytes
    assert_equal "ca48cdc9c95700000000ffff", hex(Zlib.__deflate_block("hello ", -1, false))   # zlib's SYNC_FLUSH bytes
    assert_equal "0300", hex(Zlib.__deflate_block("", -1, true))
    assert_equal "000000ffff", hex(Zlib.__deflate_block("", -1, false))     # nothing to write: the sync marker alone, as zlib's
  end

  def test_deflate
    assert_equal HELLO_Z, hex(Zlib.deflate("hello"))
    assert_equal "789c030000000001", hex(Zlib.deflate(""))
    assert_equal HELLO_Z, hex(Zlib::Deflate.deflate("hello"))
    assert_equal "7801", hex(Zlib.deflate("a", 0).byteslice(0, 2))
    # level 0 stores the bytes, as zlib does
    assert_equal HELLO_STORED, hex(Zlib::Deflate.deflate("hello", 0))
    assert_equal "7801011700e8ff" + hex("hello hello hello hello") + "680308b1", hex(Zlib.deflate("hello hello hello hello", 0))
    assert_equal "7801010000ffff00000001", hex(Zlib.deflate("", 0))
    assert_equal "1f8b080000000000000301" + "0300fcff616263c241243503000000", hex(Zlib.gzip("abc", level: 0))
    d = Zlib::Deflate.new(0)
    assert_equal "7801000300fcff616263000000ffff", hex(d.deflate("abc", Zlib::SYNC_FLUSH))
    assert_equal "010000ffff024d0127", hex(d.finish)
    assert_equal "7801010300fcff616263024d0127", hex(Zlib::Deflate.new(0).deflate("abc", Zlib::FINISH))
    assert_equal "7801", hex(Zlib.deflate("a", 1).byteslice(0, 2))
    assert_equal "785e", hex(Zlib.deflate("a", 5).byteslice(0, 2))
    assert_equal "78da", hex(Zlib.deflate("a", 9).byteslice(0, 2))
    assert_equal "ASCII-8BIT", Zlib.deflate("a").encoding.to_s
  end

  def test_deflate_round_trips
    z = Zlib.deflate(TEXT)
    assert_true z.bytesize < TEXT.bytesize
    assert_equal TEXT, Zlib.inflate(z)
    assert_equal "789c", hex(z.byteslice(0, 2))
    assert_equal "e26869df", hex(z.byteslice(-4, 4))        # adler32 of TEXT (3798493663), big-endian
    [0, 1, 6, 9].each { |lv| assert_equal TEXT, Zlib.inflate(Zlib.deflate(TEXT, lv)) }
    big = "ab" * 40000                                      # past the 64K ring
    assert_equal big, Zlib.inflate(Zlib.deflate(big))
    assert_true Zlib.deflate(big).bytesize < 1000
    period = ""
    i = 0
    while i < 70000
      period << ((i * 7919) % 251).chr
      i += 1
    end
    long = period + period.byteslice(0, 30000)              # no match within 32K for the first 70000 bytes
    assert_equal long, Zlib.inflate(Zlib.deflate(long))
  end

  def test_gzip
    assert_equal HELLO_GZ, hex(Zlib.gzip("hello"))
    assert_equal "1f8b080000000000000303000000000000000000", hex(Zlib.gzip(""))
    assert_equal "1f8b0800000000000403", hex(Zlib.gzip("hello", level: 1).byteslice(0, 10))
    assert_equal 2, Zlib.gzip("hello", level: 9).getbyte(8)
    assert_equal TEXT, Zlib.gunzip(Zlib.gzip(TEXT))
  end

  def test_deflate_stream_sync_flush
    d = Zlib::Deflate.new
    a = d.deflate("hello ", Zlib::SYNC_FLUSH)
    assert_equal "789cca48cdc9c95700000000ffff", hex(a)
    b = d.deflate("world", Zlib::FINISH)
    assert_equal "2bcf2fca4901001a0b045d", hex(b)              # CRuby's bytes: literals only
    assert_equal "hello world", Zlib.inflate(a + b)
    assert_equal 11, d.total_in
    assert_equal 25, d.total_out
    assert_equal Zlib.adler32("hello world"), d.adler
    assert_true d.finished?
    assert_equal "", d.finish
    assert_raise(Zlib::BufError, "buffer error") { d.deflate("x", Zlib::FINISH) }
  end

  def test_deflate_stream_buffers_until_flush
    d = Zlib::Deflate.new
    assert_equal "", d.deflate("hel")
    d << "lo"
    assert_equal 5, d.avail_in
    assert_equal "", d.deflate("", Zlib::NO_FLUSH)
    assert_equal HELLO_Z, hex(d.finish)
    assert_equal 0, d.avail_in
  end

  def test_deflate_stream_shapes_and_errors
    assert_equal HELLO_RAW, hex(Zlib::Deflate.new(-1, -15).deflate("hello", Zlib::FINISH))
    g = Zlib::Deflate.new(-1, 31).deflate("hello", Zlib::FINISH)
    assert_equal HELLO_GZ, hex(g)
    d = Zlib::Deflate.new
    d.params(1, 0)
    assert_equal "7801", hex(d.deflate("aaaa", Zlib::FINISH).byteslice(0, 2))
    d = Zlib::Deflate.new
    d.close
    assert_true d.closed?
    assert_raise(Zlib::Error, "stream is not ready") { d.deflate("x") }
    assert_raise(NotImplementedError) { Zlib::Deflate.new.set_dictionary("x") }
    d = Zlib::Deflate.new
    d.deflate("abc")
    d.reset
    assert_equal 0, d.total_in
    assert_equal "789c030000000001", hex(d.finish)
    d = Zlib::Deflate.new
    assert_equal 0, d.avail_out
    assert_equal Zlib::UNKNOWN, d.data_type
    assert_false d.finished?
    assert_equal "", d.flush_next_out
    # a level outside -1..9 is a stream error at new, as zlib's deflateInit
    assert_raise(Zlib::StreamError, "stream error") { Zlib::Deflate.new(10) }
    assert_raise(Zlib::StreamError, "stream error") { Zlib::Deflate.new(-2) }
    assert_raise(Zlib::StreamError, "stream error") { Zlib.deflate("a", 10) }
    assert_raise(Zlib::StreamError, "stream error") { Zlib.gzip("a", level: 10) }
    assert_raise(Zlib::StreamError, "stream error") { Zlib::GzipWriter.new(MemIO.new, 10) }
    assert_raise(Zlib::StreamError, "stream error") { Zlib::Deflate.new.params(10, 0) }
  end

  def test_inflate_stream
    z = unhex(HELLO_Z)
    i = Zlib::Inflate.new
    assert_equal "h", i.inflate(z.byteslice(0, 4))       # the bytes of the block under way, as zlib answers them
    assert_false i.finished?
    assert_equal "", i.inflate("")
    assert_raise(Zlib::BufError, "buffer error") { i.inflate(nil) }   # nil is finish
    assert_equal "ello", i.inflate(z.byteslice(4, 9))
    assert_true i.finished?
    assert_equal 13, i.total_in
    assert_equal 5, i.total_out
    assert_equal Zlib.adler32("hello"), i.adler
    assert_equal "", i.finish
    i = Zlib::Inflate.new
    assert_equal "hello", i.inflate(z + "XYZ")
    assert_equal 13, i.total_in
    assert_equal "XYZ", i.unused
    i << "more"                                          # after the end, << keeps the bytes as inflate does
    assert_equal "XYZmore", i.unused
    assert_equal "", i.inflate(nil)
    i = Zlib::Inflate.new
    i << z
    assert_equal "hello", i.finish
    i = Zlib::Inflate.new
    i << z.byteslice(0, 4)
    assert_raise(Zlib::BufError, "buffer error") { i.finish }
    assert_equal "hello", Zlib::Inflate.new(-15).inflate(unhex(HELLO_RAW))
    assert_equal "hello", Zlib::Inflate.new(47).inflate(unhex(HELLO_GZ))
    d = Zlib::Deflate.new
    a = d.deflate("hello ", Zlib::SYNC_FLUSH)
    b = d.finish
    i = Zlib::Inflate.new
    assert_equal "hello ", i.inflate(a)                  # a complete block: answered at once
    assert_equal "", i.inflate(b)
    assert_raise(NotImplementedError) { Zlib::Inflate.new.set_dictionary("x") }
    i = Zlib::Inflate.new
    i.close
    assert_raise(Zlib::Error, "stream is not ready") { i.inflate("x") }
    gz = unhex(HELLO_GZ)
    bad = gz.dup
    bad.setbyte(17, bad.getbyte(17) ^ 1)
    assert_raise(Zlib::GzipFile::CRCError) { Zlib::Inflate.new(31).inflate(bad) }
  end

  # with a block a stream hands out its output in pieces and answers nil
  def test_inflate_with_a_block
    data = "0123456789abcdef" * 5000
    z = Zlib.deflate(data)
    got = []
    assert_nil(Zlib::Inflate.new.inflate(z) { |s| got << s })
    assert_equal data, got.join
    assert_equal 16384, got[0].bytesize
    inflate = Zlib::Inflate.new
    called = false
    assert_nil(inflate.inflate(z.byteslice(0, 2)) { called = true })
    assert_false called
    got = []
    assert_nil(inflate.inflate(z.byteslice(2, z.bytesize - 2)) { |s| got << s })
    assert_equal data, got.join
    assert_true inflate.finished?
    inflate = Zlib::Inflate.new
    inflate << z
    got = []
    assert_nil(inflate.finish { |s| got << s })
    assert_equal data, got.join
    assert_raise(Zlib::BufError) { Zlib::Inflate.new.inflate(nil) { } }
    assert_equal 5, Zlib::Inflate.new.inflate(z) { break 5 }
  end

  def test_inflate_with_a_buffer
    buffer = "old"
    r = Zlib::Inflate.new.inflate(Zlib.deflate("hello"), buffer: buffer)
    assert_true r.equal?(buffer)
    assert_equal "hello", buffer
  end

  # what a block did not get, because it left early, comes out next
  def test_inflate_block_left_early
    data = (0...10_000).map { |n| (10_000_000 + n).to_s }.join      # 80,000 bytes
    rest = data.byteslice(16384, 80_000 - 16384)
    z = Zlib.deflate(data)
    i = Zlib::Inflate.new
    first = nil
    i.inflate(z) { |piece| first = piece; break }
    assert_equal data.byteslice(0, 16384), first
    assert_true i.inflate("") == rest
    assert_equal "", i.inflate("")

    i = Zlib::Inflate.new
    begin
      i.inflate(z) { |_| raise "stop" }
    rescue RuntimeError
    end
    assert_true i.finish == rest

    i = Zlib::Inflate.new
    i.inflate(z) { |_| break }
    pieces = []
    assert_equal nil, i.inflate("") { |piece| pieces << piece }
    assert_equal [16384, 16384, 16384, 14464], pieces.map { |piece| piece.bytesize }
    assert_true pieces.join == rest
  end

  # The stream cannot be used from inside its own block: the output still to
  # come would be lost or out of order. CRuby raises ThreadError for some of
  # these calls and InProgressError for the others.
  def test_call_from_inside_the_block
    data = (0...10_000).map { |n| (10_000_000 + n).to_s }.join      # 80,000 bytes
    z = Zlib.deflate(data)
    i = Zlib::Inflate.new
    got = []
    i.inflate(z) do |piece|
      got << piece
      assert_raise(Zlib::InProgressError) { i.inflate("") { |_| } }
      assert_raise(Zlib::InProgressError) { i.inflate("x") }
      assert_raise(Zlib::InProgressError) { i.inflate("x", buffer: 1) }
      assert_raise(Zlib::InProgressError) { i.finish { |_| } }
      assert_raise(Zlib::InProgressError) { i << "x" }
      assert_raise(Zlib::InProgressError) { i.reset }
      assert_raise(Zlib::InProgressError) { i.close }
    end
    assert_true got.join == data
    assert_equal z.bytesize, i.total_in
    assert_equal "", i.finish

    d = Zlib::Deflate.new(0)
    got = "".b
    d.deflate(data, Zlib::FINISH) do |piece|
      got << piece
      assert_raise(Zlib::InProgressError) { d.deflate("x") { |_| } }
      assert_raise(Zlib::InProgressError) { d.flush { |_| } }
      assert_raise(Zlib::InProgressError) { d.finish }
      assert_raise(Zlib::InProgressError) { d << "x" }
      assert_raise(Zlib::InProgressError) { d.reset }
      assert_raise(Zlib::InProgressError) { d.end }
    end
    assert_true Zlib.inflate(got) == data
  end

  # reset drops it
  def test_reset_after_a_block_left_early
    z = Zlib.deflate("a" * 80_000)
    hello = Zlib.deflate("hello")
    i = Zlib::Inflate.new
    i.inflate(z) { |_| break }
    i.reset
    assert_equal "hello", i.inflate(hello)
  end

  # What the buffer could not take is still there. CRuby answers all of the
  # 20000 bytes here, the piece that the block had as well.
  def test_inflate_buffer_frozen_by_the_block
    return if RUBY_ENGINE == "mruby/c"     # no frozen objects
    i = Zlib::Inflate.new
    buffer = "".dup
    assert_raise(FrozenError) do
      i.inflate(Zlib.deflate("a" * 20_000), buffer: buffer) { |_| buffer.freeze }
    end
    assert_equal 3616, i.inflate("").bytesize
  end

  def test_deflate_block_left_early
    data = "a" * 40_000
    d = Zlib::Deflate.new(0)     # level 0: the output is as long as the input
    got = "".b
    d.deflate(data, Zlib::SYNC_FLUSH) { |piece| got << piece; break }
    assert_equal 16384, got.bytesize
    d << "b"
    got << d.finish
    assert_equal data + "b", Zlib.inflate(got)
  end

  def test_inflate_block_with_a_buffer
    buffer = "old".dup
    same = []
    sizes = []
    r = Zlib::Inflate.new.inflate(Zlib.deflate("a" * 20_000), buffer: buffer) do |piece|
      same << piece.equal?(buffer)
      sizes << piece.bytesize
    end
    assert_equal nil, r
    assert_equal [true, true], same
    assert_equal [16384, 3616], sizes
    assert_equal 3616, buffer.bytesize
    Zlib::Inflate.new.inflate("", buffer: buffer) { |_| }
    assert_equal "", buffer
  end

  # a buffer that cannot be used is refused before the input is taken
  def test_inflate_bad_buffer
    i = Zlib::Inflate.new
    assert_raise(TypeError) { i.inflate(Zlib.deflate("hello"), buffer: 1) }
    assert_raise(TypeError) { i.inflate(Zlib.deflate("hello"), buffer: 1) { |_| } }
    assert_equal 0, i.total_in
    assert_equal "hello", i.inflate(Zlib.deflate("hello"))
    return if RUBY_ENGINE == "mruby/c"     # no frozen objects
    i = Zlib::Inflate.new
    assert_raise(FrozenError) { i.inflate(Zlib.deflate("hello"), buffer: "x".freeze) }
    assert_equal "hello", i.inflate(Zlib.deflate("hello"))
  end

  def test_deflate_with_a_block
    data = "0123456789abcdef" * 5000
    got = "".b
    assert_nil(Zlib::Deflate.new.deflate(data, Zlib::FINISH) { |s| got << s })
    assert_equal data, Zlib.inflate(got)
    deflate = Zlib::Deflate.new
    got = "".b
    assert_nil(deflate.deflate("abc") { |s| got << s })
    assert_nil(deflate.flush { |s| got << s })
    assert_nil(deflate.finish { |s| got << s })
    assert_equal "abc", Zlib.inflate(got)
  end

  def test_gzip_writer
    io = MemIO.new
    gz = Zlib::GzipWriter.new(io)
    gz.mtime = 0
    assert_equal 4, gz.write("ab", "cd")
    assert_equal 4, gz.pos
    assert_equal gz, gz << "e"
    assert_nil gz.puts("x")
    assert_nil gz.print("y")
    assert_equal 65, gz.putc(65)
    assert_nil gz.printf("%d", 7)
    assert_equal io, gz.close
    assert_true io.closed?
    assert_true gz.closed?
    assert_equal "abcdex\nyA7", Zlib.gunzip(io.string)
    assert_raise(Zlib::GzipFile::Error, "closed gzip stream") { gz.pos }
  end

  def test_gzip_writer_flush_and_finish
    io = MemIO.new
    gz = Zlib::GzipWriter.new(io)
    gz.mtime = 0
    gz.write("ab")
    gz.flush
    assert_equal "1f8b08000000000000034a4c02000000ffff", hex(io.string)
    gz.write("cd")
    assert_equal io, gz.finish
    assert_false io.closed?
    assert_equal "1f8b08000000000000034a4c02000000ffff4b4e010011cd82ed04000000", hex(io.string)
    assert_equal "abcd", Zlib.gunzip(io.string)
    assert_equal Zlib.crc32("abcd"), gz.crc
  end

  def test_gzip_writer_header_fields
    io = MemIO.new
    gz = Zlib::GzipWriter.new(io)
    gz.mtime = 0
    gz.orig_name = "a.txt"
    gz.comment = "cmt"
    gz.write("x")
    gz.close
    assert_equal "1f8b0818000000000003612e74787400636d7400ab00008316dc8c01000000", hex(io.string)
    io = MemIO.new
    gz = Zlib::GzipWriter.new(io)
    gz.write("x")
    gz.flush
    assert_raise(Zlib::GzipFile::Error, "header is already written") { gz.orig_name = "a" }
    gz.close
    io = MemIO.new
    gz = Zlib::GzipWriter.new(io, 1)
    gz.mtime = 0
    gz.write("x")
    gz.close
    assert_equal "1f8b0800000000000403", hex(io.string.byteslice(0, 10))
    assert_equal 1, gz.level
    io = MemIO.new
    gz = Zlib::GzipWriter.new(io)
    assert_equal 0, gz.mtime.to_i
    assert_equal(-1, gz.level)
    assert_equal 3, gz.os_code
    assert_nil gz.orig_name
    assert_false gz.sync
    gz.write("x")
    gz.close
    assert_true io.string.byteslice(4, 4) != "\0\0\0\0"       # mtime defaults to now
    io = MemIO.new
    assert_equal :ret, Zlib::GzipWriter.wrap(io) { |g| g.write("w"); :ret }
    assert_true io.closed?
    assert_equal "w", Zlib.gunzip(io.string)
  end

  def test_gzip_reader
    r = Zlib::GzipReader.new(MemIO.new(unhex(GZ_FLAGS)))
    assert_equal "name.txt", r.orig_name
    assert_equal "a comment", r.comment
    assert_equal 1700000000, r.mtime.to_i
    assert_equal 3, r.os_code
    assert_equal(-1, r.level)
    assert_equal 0, r.crc
    assert_equal "hello", r.read
    assert_equal Zlib.crc32("hello"), r.crc
    assert_equal MemIO, r.to_io.class
    r = Zlib::GzipReader.new(MemIO.new(Zlib.gzip("l1\nl2\nl3")))
    assert_equal "l1\n", r.gets
    assert_equal 1, r.lineno
    assert_equal "l2", r.read(2)
    assert_equal 5, r.pos
    assert_false r.eof?
    assert_equal ["\n", "l3"], r.readlines
    assert_true r.eof?
    assert_equal "", r.read
    assert_nil r.read(1)
    r.rewind
    assert_equal 0, r.pos
    assert_equal 0, r.lineno
    assert_equal "l", r.getc
    assert_equal 49, r.getbyte
    assert_equal "\n", r.readchar
    lines = []
    r.each_line { |l| lines << l }
    assert_equal ["l2\n", "l3"], lines
    r.rewind
    buf = "old"
    assert_equal "l1\nl2\nl3", r.read(100, buf)
    assert_equal "l1\nl2\nl3", buf
    r.rewind
    assert_equal "l1\n", r.readpartial(3)
    r.read
    assert_raise(EOFError) { r.readpartial(1) }
    assert_raise(EOFError) { r.readline }
    r.rewind
    r.ungetc("Z")
    assert_equal "Zl1\n", r.gets
    r = Zlib::GzipReader.new(MemIO.new(unhex(HELLO_GZ) + "TRAIL"))
    assert_equal "hello", r.read
    assert_equal "TRAIL", r.unused
    assert_nil Zlib::GzipReader.new(MemIO.new(unhex(HELLO_GZ))).unused
    io = MemIO.new(unhex(HELLO_GZ))
    assert_equal "hello", Zlib::GzipReader.wrap(io) { |g| g.read }
    assert_true io.closed?
    assert_equal "UTF-8", Zlib::GzipReader.new(MemIO.new(unhex(HELLO_GZ))).external_encoding.to_s
    bytes = []
    Zlib::GzipReader.new(MemIO.new(unhex(HELLO_GZ))).each_byte { |b| bytes << b }
    assert_equal [104, 101, 108, 108, 111], bytes
    if "".respond_to?(:force_encoding)
      assert_equal "UTF-8", Zlib::GzipReader.new(MemIO.new(unhex(HELLO_GZ))).read.encoding.to_s
    end
  end

  # A limit cut inside a UTF-8 character moves to the character's end, as
  # CRuby's gzreader_charboundary; an invalid sequence is cut as it is
  def test_gzip_reader_gets_limit_completes_a_character
    gz = Zlib.gzip("あいう\nxyz\n")
    [[1, "あ"], [2, "あ"], [3, "あ"], [4, "あい"], [6, "あい"], [9, "あいう"], [10, "あいう\n"]].each do |limit, line|
      r = Zlib::GzipReader.new(MemIO.new(gz))
      assert_equal line, r.gets(limit)
      assert_equal line.bytesize, r.pos
    end
    r = Zlib::GzipReader.new(MemIO.new(gz))
    assert_equal ["あ", "いう\n", "xyz\n", nil], [r.gets(1), r.gets, r.gets(1000), r.gets(1)]
    r = Zlib::GzipReader.new(MemIO.new(Zlib.gzip("aあ")))
    assert_equal ["a", "あ", nil], [r.gets(1), r.gets(1), r.gets(1)]
    r = Zlib::GzipReader.new(MemIO.new(Zlib.gzip("あ\n\n\nい")))
    assert_equal ["あ", "い"], [r.gets("", 1), r.gets("", 1)]
    r = Zlib::GzipReader.new(MemIO.new(Zlib.gzip("あいう|xyz")))
    assert_equal ["あ", "い", "う", "|"], [r.gets("|", 2), r.gets("|", 1), r.gets("|", 3), r.gets("|", 3)]
    # invalid sequences: a lead byte without its continuation bytes, and a
    # continuation byte with no lead
    assert_equal [0xe3], Zlib::GzipReader.new(MemIO.new(Zlib.gzip(unhex("e381e381827a")))).gets(1).bytes
    assert_equal [0xe3], Zlib::GzipReader.new(MemIO.new(Zlib.gzip(unhex("e37a")))).gets(1).bytes
    assert_equal [0x81], Zlib::GzipReader.new(MemIO.new(Zlib.gzip(unhex("81827a")))).gets(1).bytes
    # a character the stream ends inside is cut at the limit (CRuby answers
    # both bytes there, from the refill its completion asks for)
    assert_equal [0xe3], Zlib::GzipReader.new(MemIO.new(Zlib.gzip(unhex("e381")))).gets(1).bytes
    # getc is a character too, or one byte of an invalid sequence
    r = Zlib::GzipReader.new(MemIO.new(gz))
    assert_equal ["あ", "い", "う", "\n", "x"], [r.getc, r.getc, r.readchar, r.getc, r.getc]
    assert_equal [0x79], [r.getbyte]
    assert_equal [0xe3], Zlib::GzipReader.new(MemIO.new(Zlib.gzip(unhex("e37a")))).getc.bytes
    r = Zlib::GzipReader.new(MemIO.new(Zlib.gzip(unhex("e381"))))
    assert_equal [[0xe3], [0x81], nil], [r.getc.bytes, r.getc.bytes, r.getc]
    chars = []
    Zlib::GzipReader.new(MemIO.new(Zlib.gzip("aあ"))).each_char { |c| chars << c }
    assert_equal ["a", "あ"], chars
  end

  # read(len) and readpartial answer bytes (BINARY); read without a length,
  # gets and getc answer text (UTF-8), as CRuby's
  def test_gzip_reader_encodings
    return unless "".respond_to?(:force_encoding)
    gz = Zlib.gzip("あいう\nxyz\n")
    r = Zlib::GzipReader.new(MemIO.new(gz))
    assert_equal ["ASCII-8BIT", "ASCII-8BIT", "ASCII-8BIT", "UTF-8"], [r.read(3).encoding.to_s, r.read(0).encoding.to_s, r.readpartial(2).encoding.to_s, r.read.encoding.to_s]
    r = Zlib::GzipReader.new(MemIO.new(gz))
    assert_equal ["UTF-8", "UTF-8", "UTF-8", "UTF-8"], [r.getc.encoding.to_s, r.gets.encoding.to_s, r.readline(1).encoding.to_s, r.read.encoding.to_s]
    buf = "".b
    r = Zlib::GzipReader.new(MemIO.new(gz))
    r.read(2, buf)
    assert_equal "ASCII-8BIT", buf.encoding.to_s
  end

  # gets(sep = $/, limit = nil), as IO's: "" reads a paragraph, nil the rest,
  # an Integer alone is the limit
  def test_gzip_reader_gets_separator_and_limit
    gz = Zlib.gzip("para one line a\npara one line b\n\n\npara two\nlast")
    r = Zlib::GzipReader.new(MemIO.new(gz))
    assert_equal ["para one line a\npara one line b\n\n", "para two\nlast", nil, nil], [r.gets(""), r.gets(""), r.gets(""), r.gets("")]
    assert_equal 2, r.lineno
    r = Zlib::GzipReader.new(MemIO.new(gz))
    assert_equal ["par", "a on", "e line a\n", "pa", ""], [r.gets(3), r.gets(nil, 4), r.gets("\n", 100), r.gets("", 2), r.gets("a", 0)]
    assert_equal "ra one line b\n", r.gets(-1)
    r = Zlib::GzipReader.new(MemIO.new(gz))
    assert_equal ["para one line a\npara one line b\n\n", "para two\nlast"], r.readlines("")
    assert_equal [], r.readlines("")
    r = Zlib::GzipReader.new(MemIO.new(gz))
    assert_equal ["para one line a\npara one line b\n\n\npara two\nlast", nil], [r.gets(nil), r.gets(nil)]
    r = Zlib::GzipReader.new(MemIO.new(gz))
    assert_equal ["pa", "ra one line a\npara one line b\n\n\npara two\nlast"], [r.readline(2), r.readline(nil)]
    assert_raise(EOFError) { r.readline }
    r = Zlib::GzipReader.new(MemIO.new(gz))
    assert_equal ["para ", "one l", "ine a", "\n", "para ", "one l", "ine b", "\n", "\n", "\n", "para ", "two\n", "last"], r.readlines(5)
    r = Zlib::GzipReader.new(MemIO.new(Zlib.gzip("a\n\n\n\nb\n\n")))
    assert_equal ["a\n\n", "b\n\n", nil], [r.gets(""), r.gets(""), r.gets("")]
    r = Zlib::GzipReader.new(MemIO.new(Zlib.gzip("\n\n\na\nb")))
    assert_equal ["a\nb", nil], [r.gets(""), r.gets("")]
    lines = []
    Zlib::GzipReader.new(MemIO.new(Zlib.gzip("xaybzc"))).each_line("a", 2) { |l| lines << l }
    assert_equal ["xa", "yb", "zc"], lines
    r = Zlib::GzipReader.new(MemIO.new(Zlib.gzip("a\nb\nc\n")))
    assert_equal ["a", 1, "b", 2, "c", 3, "", 3], [r.gets("\n", 1), r.lineno, r.gets("", 1), r.lineno, r.gets(nil, 1), r.lineno, r.gets(nil, 0), r.lineno]
    assert_raise(TypeError) { r.gets(:x) }
  end

  def test_gzip_reader_errors
    assert_raise(Zlib::GzipFile::Error, "not in gzip format") { Zlib::GzipReader.new(MemIO.new("nope")) }
    assert_raise(Zlib::GzipFile::Error, "not in gzip format") { Zlib::GzipReader.new(MemIO.new("")) }
    gz = unhex(HELLO_GZ)
    bad = gz.dup
    bad.setbyte(17, bad.getbyte(17) ^ 1)
    r = Zlib::GzipReader.new(MemIO.new(bad))
    assert_equal "hello", r.read
    assert_raise(Zlib::GzipFile::CRCError, "invalid compressed data -- crc error") { r.close }
    # the trailer is checked once the data has been read to its end, as
    # CRuby's: closing after a partial read is quiet
    r = Zlib::GzipReader.new(MemIO.new(bad))
    assert_equal "hell", r.read(4)
    assert_equal MemIO, r.close.class
    r = Zlib::GzipReader.new(MemIO.new(bad))
    r.read(1)
    assert_equal MemIO, r.finish.class
    r = Zlib::GzipReader.new(MemIO.new(bad))
    assert_equal "hello", r.read(1000)
    assert_raise(Zlib::GzipFile::CRCError) { r.close }
    r = Zlib::GzipReader.new(MemIO.new(bad))
    assert_equal "hello", r.gets
    assert_raise(Zlib::GzipFile::CRCError) { r.close }
    # open closes the File it opened when new refuses it, as CRuby's does;
    # wrap leaves the caller's io to the caller
    io = MemIO.new("nope")
    assert_raise(Zlib::GzipFile::Error, "not in gzip format") { Zlib::GzipReader.__wrap(true, io) }
    assert_true io.closed?
    io = MemIO.new("nope")
    assert_raise(Zlib::GzipFile::Error, "not in gzip format") { Zlib::GzipReader.wrap(io) }
    assert_false io.closed?
    bad = gz.dup
    bad.setbyte(24, 1)
    r = Zlib::GzipReader.new(MemIO.new(bad))
    r.read
    assert_raise(Zlib::GzipFile::LengthError, "invalid compressed data -- length error") { r.close }
    r = Zlib::GzipReader.new(MemIO.new(gz.byteslice(0, 17)))
    r.read
    assert_raise(Zlib::GzipFile::NoFooter, "footer is not found") { r.finish }
    assert_raise(Zlib::GzipFile::Error, "unexpected end of file") { Zlib::GzipReader.new(MemIO.new(gz.byteslice(0, 14))) }
    r = Zlib::GzipReader.new(MemIO.new(gz))
    r.close
    assert_raise(Zlib::GzipFile::Error, "closed gzip stream") { r.read }
  end

  # In the test binary that carries every gem, picoruby-vfs routes File to
  # a mounted volume, and nothing is mounted unless a test mounts it: a RAM
  # littlefs at "/" then, as the vfs and yaml tests do. Without vfs the
  # host's File writes the host filesystem.
  def test_gzip_file_open_with_a_path
    if Object.const_defined?(:VFS)
      skip("no Littlefs in this binary") unless Object.const_defined?(:Littlefs)
      unless VFS::VOLUMES.any? { |v| v[:mountpoint] == "/" }
        fs = Littlefs.new(:flash, label: "ZLIBTEST")
        fs.mkfs
        VFS.mount(fs, "/")
      end
      path = "/zlib_test.gz"
    else
      path = "#{ENV['TMPDIR'] || '/tmp'}/picoruby_zlib_test.gz"
    end
    Zlib::GzipWriter.open(path) { |g| g.write("by path") }
    assert_equal "by path", Zlib::GzipReader.open(path) { |g| g.read }
    File.unlink(path)
  end

  def test_gzip_round_trip_through_io            # ActiveSupport::Gzip's and Rack::Deflater's spelling
    out = MemIO.new
    gz = Zlib::GzipWriter.new(out, nil, nil)
    gz.write(TEXT)
    gz.close
    assert_equal TEXT, Zlib::GzipReader.wrap(MemIO.new(out.string)) { |g| g.read }
    out = MemIO.new
    gz = Zlib::GzipWriter.new(out)
    gz.write("chunk one ")
    gz.flush
    gz.write("chunk two")
    gz.close
    assert_equal "chunk one chunk two", Zlib.gunzip(out.string)
  end

  def test_gzip_writer_after_finish
    io = MemIO.new
    gz = Zlib::GzipWriter.new(io)
    gz.mtime = 0
    gz.write("a")
    gz.finish
    assert_raise(Zlib::GzipFile::Error, "closed gzip stream") { gz.write("more") }
    assert_raise(Zlib::GzipFile::Error, "closed gzip stream") { gz << "more" }
    assert_raise(Zlib::GzipFile::Error, "closed gzip stream") { gz.flush }
    assert_equal "a", Zlib.gunzip(io.string)
    assert_equal 1, gz.pos
  end

  def test_gzip_writer_puts_an_array
    io = MemIO.new
    gz = Zlib::GzipWriter.new(io)
    gz.puts(["a", "b"], "c\n", [])
    gz.close
    assert_equal "a\nb\nc\n", Zlib.gunzip(io.string)
  end
end
