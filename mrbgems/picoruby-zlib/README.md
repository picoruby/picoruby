# picoruby-zlib

CRuby's `zlib` with the API of CRuby, over a DEFLATE implementation of the
gem's own: `Zlib.deflate`/`inflate`, `gzip`/`gunzip`, `crc32`/`adler32`, the
`Deflate` and `Inflate` streams, and `GzipWriter`/`GzipReader` over an IO.
No libz: the C (`src/zlib.c`) is a port of spinel's `packages/zlib/sp_zlib.c`
(https://github.com/matz/spinel, MIT) to mruby's API, so it builds wherever
PicoRuby does. For the mruby VM.

```ruby
require 'zlib'

z = Zlib.deflate("hello" * 100)        # a zlib stream
Zlib.inflate(z)                        # => "hellohello..."
g = Zlib.gzip("hello", level: 9)       # a gzip member
Zlib.gunzip(g)                         # => "hello"
Zlib.crc32("abc")                      # => 891568578
Zlib.adler32("bc", Zlib.adler32("a"))  # => Zlib.adler32("abc")

io = StringIO.new                      # or a File: anything with write
gz = Zlib::GzipWriter.new(io)
gz.write("some text")
gz.close
Zlib::GzipReader.wrap(StringIO.new(io.string)) { |r| r.read }  # => "some text"

d = Zlib::Deflate.new
d.deflate("chunk one", Zlib::SYNC_FLUSH)   # a block for what was given so far
d.deflate("chunk two", Zlib::FINISH)       # the last block and the trailer
```

## How it works

The C does three things: the checksums, an inflater (stored, fixed- and
dynamic-Huffman blocks, the zlib and gzip wrappers and their checksums) that
runs in one shot or as far as the input so far goes, and one deflate block
at a time (LZ77 over a hash chain, written as a fixed-Huffman block, or
stored blocks at level 0). The Ruby does everything with state: the headers
and trailers, the checksums over a stream's input, the streams that buffer
their input until a flush or the finish, and the gzip file classes.
`GzipWriter` and `Deflate` write a block per flush, so a response written in
pieces with `flush` between them streams, as CRuby's does; `Inflate` answers
each piece's bytes as it comes, keeping the block under way and the last
32 KB of output for the next.

The gzip classes call only `read`, `write`, `close` and `respond_to?` on the
io: a File, a StringIO or anything with those works.

## Differences from CRuby

- Deflate writes fixed-Huffman blocks (zlib builds a dynamic table per
  block, or stores the bytes when that is smaller), so the output is larger
  than zlib's: a little for text, up to about 6% for incompressible input,
  which a fixed block cannot store as it is. Level 0 stores the bytes, as
  zlib's does. Every inflater reads it. `Zlib.deflate(str)` is one block;
  the level sets how deep the match search goes, with zlib's parameters.
- `Zlib.gzip` writes mtime 0 in the header (CRuby writes the current time);
  `GzipWriter` writes the current time unless `mtime=` was called, as CRuby.
- The gzip header's OS byte is 3 (`OS_UNIX`) everywhere; CRuby's is its
  libz's (19 on macOS).
- `deflate`, `inflate`, `flush` and `finish` with a block make all their
  output before the first call of the block; CRuby makes it piece by piece.
  The block of a `Deflate` gets all of it, down to a last piece that is not
  full; CRuby gives full pieces of 16384 bytes and keeps the remainder for a
  later call or `finish`. The bytes joined are the same.
- From inside the block of a stream, its `deflate`, `inflate`, `flush`,
  `finish`, `<<`, `reset` and `close` raise InProgressError. CRuby raises
  ThreadError for some of them.
- No preset dictionaries (`set_dictionary` raises NotImplementedError), no
  `crc32_combine`/`adler32_combine`, `Zlib.dump`/`load`, `GzipReader.zcat`,
  `each_entry`. `params` changes the level alone; `FULL_FLUSH` is
  `SYNC_FLUSH`; `PARTIAL_FLUSH` is `NO_FLUSH`.
- A multi-member gzip file answers its first member; `GzipReader#unused`
  holds the rest (as CRuby without `each_entry`). `Inflate#unused` exists
  too, for the bytes after a stream.
- `Zlib::Inflate.new(31)` on a gzip trailer that does not match raises
  `Zlib::GzipFile::CRCError`/`LengthError` where CRuby raises
  `Zlib::DataError`.
- A gzip header with FHCRC is accepted and checked (RFC 1952); CRuby
  refuses that flag. The reserved flag bits are refused as CRuby refuses
  them.
- `GzipReader` reads the whole io at construction and inflates it in one
  go, so it holds the compressed and the inflated bytes at once where CRuby
  reads the io as it goes; `getc` and `each_char` are bytes.
- `Zlib.zlib_version` answers "1.2.12", the version of the format tables
  this follows.
