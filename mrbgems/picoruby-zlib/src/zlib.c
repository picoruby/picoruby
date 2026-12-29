/*
 * zlib.c -- DEFLATE (RFC 1951), zlib (RFC 1950) and gzip (RFC 1952) for
 * picoruby-zlib, on mruby's C API. The checksums, the inflater and the
 * deflater are a port of sp_zlib.c from spinel (https://github.com/matz/spinel,
 * packages/zlib), whose runtime calls are replaced by mruby's: the input is
 * an mruby String, the output grows as one, and a fault raises a Zlib
 * exception.
 *
 * Inflate is complete: stored, fixed-Huffman and dynamic-Huffman blocks,
 * the zlib and gzip wrappers and their checksums, in one shot or in pieces
 * (__inflate_blocks goes on from inside a block). Deflate is LZ77 over a
 * hash chain emitting one fixed-Huffman block per call, or stored blocks at
 * level 0; the Ruby side writes the wrappers and runs the checksums.
 *
 * sp_zlib.c is Copyright (c) 2024- Yukihiro Matsumoto (matz@ruby.or.jp)
 *
 * Permission is hereby granted, free of charge, to any person obtaining a
 * copy of this software and associated documentation files (the "Software"),
 * to deal in the Software without restriction, including without limitation
 * the rights to use, copy, modify, merge, publish, distribute, sublicense,
 * and/or sell copies of the Software, and to permit persons to whom the
 * Software is furnished to do so, subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be included in
 * all copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 * AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
 * FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
 * DEALINGS IN THE SOFTWARE.
 */
#include <stdio.h>
#include <string.h>
#include <stdint.h>
#include "mruby.h"
#include "mruby/presym.h"
#include "mruby/string.h"
#include "mruby/array.h"
#include "mruby/numeric.h"
#include "mruby/internal.h"

/* ---------------------------------------------------------------- checksums */

/* CRC-32, reflected polynomial 0xEDB88320: the table of the one-byte step */
static const uint32_t zlib_crc_table[256] = {
  0x00000000u, 0x77073096u, 0xee0e612cu, 0x990951bau, 0x076dc419u, 0x706af48fu,
  0xe963a535u, 0x9e6495a3u, 0x0edb8832u, 0x79dcb8a4u, 0xe0d5e91eu, 0x97d2d988u,
  0x09b64c2bu, 0x7eb17cbdu, 0xe7b82d07u, 0x90bf1d91u, 0x1db71064u, 0x6ab020f2u,
  0xf3b97148u, 0x84be41deu, 0x1adad47du, 0x6ddde4ebu, 0xf4d4b551u, 0x83d385c7u,
  0x136c9856u, 0x646ba8c0u, 0xfd62f97au, 0x8a65c9ecu, 0x14015c4fu, 0x63066cd9u,
  0xfa0f3d63u, 0x8d080df5u, 0x3b6e20c8u, 0x4c69105eu, 0xd56041e4u, 0xa2677172u,
  0x3c03e4d1u, 0x4b04d447u, 0xd20d85fdu, 0xa50ab56bu, 0x35b5a8fau, 0x42b2986cu,
  0xdbbbc9d6u, 0xacbcf940u, 0x32d86ce3u, 0x45df5c75u, 0xdcd60dcfu, 0xabd13d59u,
  0x26d930acu, 0x51de003au, 0xc8d75180u, 0xbfd06116u, 0x21b4f4b5u, 0x56b3c423u,
  0xcfba9599u, 0xb8bda50fu, 0x2802b89eu, 0x5f058808u, 0xc60cd9b2u, 0xb10be924u,
  0x2f6f7c87u, 0x58684c11u, 0xc1611dabu, 0xb6662d3du, 0x76dc4190u, 0x01db7106u,
  0x98d220bcu, 0xefd5102au, 0x71b18589u, 0x06b6b51fu, 0x9fbfe4a5u, 0xe8b8d433u,
  0x7807c9a2u, 0x0f00f934u, 0x9609a88eu, 0xe10e9818u, 0x7f6a0dbbu, 0x086d3d2du,
  0x91646c97u, 0xe6635c01u, 0x6b6b51f4u, 0x1c6c6162u, 0x856530d8u, 0xf262004eu,
  0x6c0695edu, 0x1b01a57bu, 0x8208f4c1u, 0xf50fc457u, 0x65b0d9c6u, 0x12b7e950u,
  0x8bbeb8eau, 0xfcb9887cu, 0x62dd1ddfu, 0x15da2d49u, 0x8cd37cf3u, 0xfbd44c65u,
  0x4db26158u, 0x3ab551ceu, 0xa3bc0074u, 0xd4bb30e2u, 0x4adfa541u, 0x3dd895d7u,
  0xa4d1c46du, 0xd3d6f4fbu, 0x4369e96au, 0x346ed9fcu, 0xad678846u, 0xda60b8d0u,
  0x44042d73u, 0x33031de5u, 0xaa0a4c5fu, 0xdd0d7cc9u, 0x5005713cu, 0x270241aau,
  0xbe0b1010u, 0xc90c2086u, 0x5768b525u, 0x206f85b3u, 0xb966d409u, 0xce61e49fu,
  0x5edef90eu, 0x29d9c998u, 0xb0d09822u, 0xc7d7a8b4u, 0x59b33d17u, 0x2eb40d81u,
  0xb7bd5c3bu, 0xc0ba6cadu, 0xedb88320u, 0x9abfb3b6u, 0x03b6e20cu, 0x74b1d29au,
  0xead54739u, 0x9dd277afu, 0x04db2615u, 0x73dc1683u, 0xe3630b12u, 0x94643b84u,
  0x0d6d6a3eu, 0x7a6a5aa8u, 0xe40ecf0bu, 0x9309ff9du, 0x0a00ae27u, 0x7d079eb1u,
  0xf00f9344u, 0x8708a3d2u, 0x1e01f268u, 0x6906c2feu, 0xf762575du, 0x806567cbu,
  0x196c3671u, 0x6e6b06e7u, 0xfed41b76u, 0x89d32be0u, 0x10da7a5au, 0x67dd4accu,
  0xf9b9df6fu, 0x8ebeeff9u, 0x17b7be43u, 0x60b08ed5u, 0xd6d6a3e8u, 0xa1d1937eu,
  0x38d8c2c4u, 0x4fdff252u, 0xd1bb67f1u, 0xa6bc5767u, 0x3fb506ddu, 0x48b2364bu,
  0xd80d2bdau, 0xaf0a1b4cu, 0x36034af6u, 0x41047a60u, 0xdf60efc3u, 0xa867df55u,
  0x316e8eefu, 0x4669be79u, 0xcb61b38cu, 0xbc66831au, 0x256fd2a0u, 0x5268e236u,
  0xcc0c7795u, 0xbb0b4703u, 0x220216b9u, 0x5505262fu, 0xc5ba3bbeu, 0xb2bd0b28u,
  0x2bb45a92u, 0x5cb36a04u, 0xc2d7ffa7u, 0xb5d0cf31u, 0x2cd99e8bu, 0x5bdeae1du,
  0x9b64c2b0u, 0xec63f226u, 0x756aa39cu, 0x026d930au, 0x9c0906a9u, 0xeb0e363fu,
  0x72076785u, 0x05005713u, 0x95bf4a82u, 0xe2b87a14u, 0x7bb12baeu, 0x0cb61b38u,
  0x92d28e9bu, 0xe5d5be0du, 0x7cdcefb7u, 0x0bdbdf21u, 0x86d3d2d4u, 0xf1d4e242u,
  0x68ddb3f8u, 0x1fda836eu, 0x81be16cdu, 0xf6b9265bu, 0x6fb077e1u, 0x18b74777u,
  0x88085ae6u, 0xff0f6a70u, 0x66063bcau, 0x11010b5cu, 0x8f659effu, 0xf862ae69u,
  0x616bffd3u, 0x166ccf45u, 0xa00ae278u, 0xd70dd2eeu, 0x4e048354u, 0x3903b3c2u,
  0xa7672661u, 0xd06016f7u, 0x4969474du, 0x3e6e77dbu, 0xaed16a4au, 0xd9d65adcu,
  0x40df0b66u, 0x37d83bf0u, 0xa9bcae53u, 0xdebb9ec5u, 0x47b2cf7fu, 0x30b5ffe9u,
  0xbdbdf21cu, 0xcabac28au, 0x53b39330u, 0x24b4a3a6u, 0xbad03605u, 0xcdd70693u,
  0x54de5729u, 0x23d967bfu, 0xb3667a2eu, 0xc4614ab8u, 0x5d681b02u, 0x2a6f2b94u,
  0xb40bbe37u, 0xc30c8ea1u, 0x5a05df1bu, 0x2d02ef8du
};

static uint32_t
zlib_crc32(uint32_t crc, const unsigned char *p, size_t n)
{
  crc = ~crc;
  while (n--) crc = zlib_crc_table[(crc ^ *p++) & 0xff] ^ (crc >> 8);
  return ~crc;
}

static uint32_t
zlib_adler32(uint32_t adler, const unsigned char *p, size_t n)
{
  uint32_t a = adler & 0xffff, b = (adler >> 16) & 0xffff;
  /* 5552 is the largest run of bytes that cannot overflow b before the
     modulo, which is why the loop is chunked rather than reducing per byte */
  while (n) {
    size_t k = n < 5552 ? n : 5552;
    n -= k;
    while (k--) { a += *p++; b += a; }
    a %= 65521; b %= 65521;
  }
  return (b << 16) | a;
}

/* Zlib.crc32(str = "", crc = 0) / Zlib.adler32(str = "", adler = 1): the
   checksum of str continued from the one given, which is taken modulo
   2**32 as zlib's uLong argument is (-1 is 0xffffffff); nil for str answers
   the initial value whatever is given, as CRuby's do. Unsigned 32-bit, past
   mrb_int on an int32 build: mrb_uint64_value boxes it as the Integer it
   is. */
static mrb_value
zlib_checksum(mrb_state *mrb, uint32_t init, uint32_t (*step)(uint32_t, const unsigned char *, size_t))
{
  mrb_value str = mrb_nil_value();
  mrb_value start = mrb_nil_value();
  mrb_get_args(mrb, "|S!o", &str, &start);
  if (mrb_nil_p(str)) return mrb_uint64_value(mrb, init);
  uint32_t c = init;
  if (!mrb_nil_p(start)) {
    c = mrb_integer_p(start) ? (uint32_t)mrb_integer(start) : (uint32_t)mrb_as_uint64(mrb, start);
  }
  c = step(c, (const unsigned char *)RSTRING_PTR(str), (size_t)RSTRING_LEN(str));
  return mrb_uint64_value(mrb, c);
}

static mrb_value
mrb_zlib_s_crc32(mrb_state *mrb, mrb_value self)
{
  return zlib_checksum(mrb, 0, zlib_crc32);
}

static mrb_value
mrb_zlib_s_adler32(mrb_state *mrb, mrb_value self)
{
  return zlib_checksum(mrb, 1, zlib_adler32);
}

static mrb_value
mrb_zlib_s_crc_table(mrb_state *mrb, mrb_value self)
{
  mrb_value ary = mrb_ary_new_capa(mrb, 256);
  int ai = mrb_gc_arena_save(mrb);
  for (int i = 0; i < 256; i++) {
    mrb_ary_push(mrb, ary, mrb_uint64_value(mrb, zlib_crc_table[i]));
    mrb_gc_arena_restore(mrb, ai);
  }
  return ary;
}

/* --------------------------------------------------------------- the sink */

/* The output grows as an mruby String, so a raise on the way leaks nothing
   and the result is the String itself. `len` is what has been written;
   the String's own length is set once at the end (zlib_out_finish). */
typedef struct { mrb_state *mrb; mrb_value str; mrb_int len, cap; } zlib_out;

static void
zlib_out_init(zlib_out *o, mrb_state *mrb, mrb_int capa)
{
  if (capa < 64) capa = 64;
  o->mrb = mrb;
  o->str = mrb_str_new_capa(mrb, capa);
  o->len = 0;
  o->cap = capa;
}

static void
zlib_out_reserve(zlib_out *o, mrb_int extra)
{
  if (o->len + extra <= o->cap) return;
  mrb_int cap = o->cap;
  /* doubling stops short of overflowing mrb_int (an int32 build inflating
     past a gigabyte); the exact size is asked for, and mruby raises if
     that is too much */
  while (cap < o->len + extra) {
    if (cap > MRB_INT_MAX / 2) { cap = o->len + extra; break; }
    cap *= 2;
  }
  mrb_str_resize(o->mrb, o->str, cap);
  o->cap = cap;
}

#define ZLIB_OUT_PTR(o) ((unsigned char *)RSTRING_PTR((o)->str))

static void
zlib_out_byte(zlib_out *o, unsigned char c)
{
  zlib_out_reserve(o, 1);
  ZLIB_OUT_PTR(o)[o->len++] = c;
}

static void
zlib_out_write(zlib_out *o, const unsigned char *src, size_t n)
{
  zlib_out_reserve(o, (mrb_int)n);
  memcpy(ZLIB_OUT_PTR(o) + o->len, src, n);
  o->len += (mrb_int)n;
}

/* An LZ77 back-reference may overlap its own output (dist 1 repeats one
   byte len times), so this copies forward one byte at a time. -1 when the
   distance reaches before the start of the output. */
static int
zlib_out_repeat(zlib_out *o, size_t dist, size_t len)
{
  if (dist == 0 || (mrb_int)dist > o->len) return -1;
  zlib_out_reserve(o, (mrb_int)len);
  unsigned char *p = ZLIB_OUT_PTR(o);
  size_t from = (size_t)o->len - dist;
  for (size_t i = 0; i < len; i++) p[o->len + (mrb_int)i] = p[from + i];
  o->len += (mrb_int)len;
  return 0;
}

static mrb_value
zlib_out_finish(zlib_out *o)
{
  mrb_str_resize(o->mrb, o->str, o->len);
  RSTR_ENCODING_SET(mrb_str_ptr(o->str), MRB_STR_ENCODING_BINARY);
  return o->str;
}

/* A first size for the output of n input bytes: three times them, short of
   overflowing mrb_int on an int32 build (the output grows as needed) */
static mrb_int
zlib_out_guess(size_t n)
{
  if (n > (size_t)(MRB_INT_MAX / 3)) return (mrb_int)(MRB_INT_MAX / 3);
  return (mrb_int)(n * 3);
}

/* ------------------------------------------------------------ the errors */

static struct RClass *
zlib_error_class(mrb_state *mrb, const char *name)
{
  struct RClass *zlib = mrb_module_get_id(mrb, MRB_SYM(Zlib));
  return mrb_class_get_under(mrb, zlib, name);
}

static struct RClass *
zlib_gzip_error_class(mrb_state *mrb, const char *name)
{
  struct RClass *zlib = mrb_module_get_id(mrb, MRB_SYM(Zlib));
  struct RClass *gz = mrb_class_get_under(mrb, zlib, "GzipFile");
  return mrb_class_get_under(mrb, gz, name);
}

/* ------------------------------------------------------------- bit reader */

/* DEFLATE packs bits low-order first within each byte. The reader tells a
   stream that ended mid-code (`eof`: the input is truncated, Zlib::BufError)
   from a malformed one (`err` names the fault, Zlib::DataError). */
typedef struct {
  const unsigned char *src;
  size_t len, pos;
  uint32_t bitbuf;
  int bitcnt;
  int eof;
  const char *err;
} zlib_in;

static int
zlib_in_bits(zlib_in *s, int need)
{
  while (s->bitcnt < need) {
    if (s->pos >= s->len) { s->eof = 1; return -1; }
    s->bitbuf |= (uint32_t)s->src[s->pos++] << s->bitcnt;
    s->bitcnt += 8;
  }
  int v = (int)(s->bitbuf & ((1u << need) - 1));
  s->bitbuf >>= need;
  s->bitcnt -= need;
  return v;
}

/* ---------------------------------------------------------- Huffman codes */

/* Canonical Huffman decoded by walking code lengths: counts[l] is how many
   symbols have length l, symbols lists them in that order. */
typedef struct { int counts[16]; int symbols[288]; } zlib_huff;

/* -1 for an over-subscribed set (more codes at some length than the tree
   holds) or an incomplete one, which zlib refuses too, except the one it
   allows: a single code of one bit (a block with one distance code). */
static int
zlib_huff_build(zlib_huff *h, const unsigned char *lengths, int n)
{
  for (int i = 0; i < 16; i++) h->counts[i] = 0;
  for (int i = 0; i < n; i++) h->counts[lengths[i]]++;
  if (h->counts[0] == n) return 0;
  int left = 1, max = 0;
  for (int l = 1; l < 16; l++) {
    left <<= 1;
    left -= h->counts[l];
    if (left < 0) return -1;
    if (h->counts[l]) max = l;
  }
  if (left > 0 && max != 1) return -1;
  int offs[16];
  offs[1] = 0;
  for (int l = 1; l < 15; l++) offs[l + 1] = offs[l] + h->counts[l];
  for (int i = 0; i < n; i++)
    if (lengths[i]) h->symbols[offs[lengths[i]]++] = i;
  return 0;
}

/* One symbol, or -1 with eof set (input ran out) or err set to `bad` (no
   code of any length matched). */
static int
zlib_huff_decode(zlib_in *s, const zlib_huff *h, const char *bad)
{
  int code = 0, first = 0, index = 0;
  for (int l = 1; l < 16; l++) {
    int b = zlib_in_bits(s, 1);
    if (b < 0) return -1;
    code |= b;
    int count = h->counts[l];
    if (code - first < count) return h->symbols[index + (code - first)];
    index += count;
    first += count;
    first <<= 1;
    code <<= 1;
  }
  s->err = bad;
  return -1;
}

/* ----------------------------------------------------------- length tables */

static const unsigned short ZLIB_LEN_BASE[29] = {
  3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59,
  67, 83, 99, 115, 131, 163, 195, 227, 258
};
static const unsigned char ZLIB_LEN_EXTRA[29] = {
  0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3,
  4, 4, 4, 4, 5, 5, 5, 5, 0
};
static const unsigned short ZLIB_DIST_BASE[30] = {
  1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513,
  769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577
};
static const unsigned char ZLIB_DIST_EXTRA[30] = {
  0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8,
  9, 9, 10, 10, 11, 11, 12, 12, 13, 13
};

/* ----------------------------------------------------------------- inflate */

static int
zlib_block_stored(zlib_in *s, zlib_out *o)
{
  s->bitbuf = 0; s->bitcnt = 0;              /* a stored block starts byte-aligned */
  if (s->pos + 4 > s->len) { s->eof = 1; return -1; }
  unsigned len  = (unsigned)s->src[s->pos] | ((unsigned)s->src[s->pos + 1] << 8);
  unsigned nlen = (unsigned)s->src[s->pos + 2] | ((unsigned)s->src[s->pos + 3] << 8);
  s->pos += 4;
  if ((len ^ 0xffff) != nlen) { s->err = "invalid stored block lengths"; return -1; }
  if (s->pos + len > s->len) { s->eof = 1; return -1; }
  zlib_out_write(o, s->src + s->pos, len);
  s->pos += len;
  return 0;
}

/* One literal, or one match with its length and distance: 0; 1 at the end
   of the block; -1 for a fault or the input ending inside the symbol, when
   nothing has been written for it */
static int
zlib_block_code(zlib_in *s, zlib_out *o, const zlib_huff *lit, const zlib_huff *dist)
{
  int sym = zlib_huff_decode(s, lit, "invalid literal/length code");
  if (sym < 0) return -1;
  if (sym < 256) { zlib_out_byte(o, (unsigned char)sym); return 0; }
  if (sym == 256) return 1;                     /* end of block */
  sym -= 257;
  if (sym >= 29) { s->err = "invalid literal/length code"; return -1; }
  int extra = zlib_in_bits(s, ZLIB_LEN_EXTRA[sym]);
  if (extra < 0) return -1;
  size_t len = (size_t)ZLIB_LEN_BASE[sym] + (size_t)extra;
  int dsym = zlib_huff_decode(s, dist, "invalid distance code");
  if (dsym < 0) return -1;
  if (dsym >= 30) { s->err = "invalid distance code"; return -1; }
  int dextra = zlib_in_bits(s, ZLIB_DIST_EXTRA[dsym]);
  if (dextra < 0) return -1;
  size_t d = (size_t)ZLIB_DIST_BASE[dsym] + (size_t)dextra;
  if (zlib_out_repeat(o, d, len) < 0) { s->err = "invalid distance too far back"; return -1; }
  return 0;
}

static int
zlib_block_codes(zlib_in *s, zlib_out *o, const zlib_huff *lit, const zlib_huff *dist)
{
  for (;;) {
    int rc = zlib_block_code(s, o, lit, dist);
    if (rc) return rc < 0 ? -1 : 0;
  }
}

/* The fixed codes of RFC 1951 3.2.6, built as zlib builds them: 32
   distance codes, of which 30 and 31 are refused when decoded, so the set
   is complete */
static void
zlib_fixed_tables(zlib_huff *lit, zlib_huff *dist)
{
  unsigned char l[288], d[32];
  int i = 0;
  for (; i < 144; i++) l[i] = 8;
  for (; i < 256; i++) l[i] = 9;
  for (; i < 280; i++) l[i] = 7;
  for (; i < 288; i++) l[i] = 8;
  for (i = 0; i < 32; i++) d[i] = 5;
  zlib_huff_build(lit, l, 288);
  zlib_huff_build(dist, d, 32);
}

/* The order the dynamic-block header lists code-length code lengths in */
static const unsigned char ZLIB_CLEN_ORDER[19] = {
  16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15
};

/* The two codes of a dynamic block, read from its header */
static int
zlib_dynamic_tables(zlib_in *s, zlib_huff *lit, zlib_huff *dist)
{
  int hlit  = zlib_in_bits(s, 5); if (hlit  < 0) return -1;
  int hdist = zlib_in_bits(s, 5); if (hdist < 0) return -1;
  int hclen = zlib_in_bits(s, 4); if (hclen < 0) return -1;
  int nlen = hlit + 257, ndist = hdist + 1, ncode = hclen + 4;
  if (nlen > 286 || ndist > 30) { s->err = "too many length or distance symbols"; return -1; }

  unsigned char clens[19];
  memset(clens, 0, sizeof clens);
  for (int i = 0; i < ncode; i++) {
    int v = zlib_in_bits(s, 3);
    if (v < 0) return -1;
    clens[ZLIB_CLEN_ORDER[i]] = (unsigned char)v;
  }
  zlib_huff clh;
  if (zlib_huff_build(&clh, clens, 19) < 0) { s->err = "invalid code lengths set"; return -1; }

  unsigned char lengths[288 + 30];
  memset(lengths, 0, sizeof lengths);
  int n = 0;
  while (n < nlen + ndist) {
    int sym = zlib_huff_decode(s, &clh, "invalid code lengths set");
    if (sym < 0) return -1;
    if (sym < 16) { lengths[n++] = (unsigned char)sym; continue; }
    int rep = 0;
    unsigned char val = 0;
    if (sym == 16) {
      if (n == 0) { s->err = "invalid bit length repeat"; return -1; }
      val = lengths[n - 1];
      int e = zlib_in_bits(s, 2); if (e < 0) return -1;
      rep = 3 + e;
    }
    else if (sym == 17) { int e = zlib_in_bits(s, 3); if (e < 0) return -1; rep = 3 + e; }
    else                { int e = zlib_in_bits(s, 7); if (e < 0) return -1; rep = 11 + e; }
    if (n + rep > nlen + ndist) { s->err = "invalid bit length repeat"; return -1; }
    while (rep--) lengths[n++] = val;
  }
  if (lengths[256] == 0) { s->err = "invalid code -- missing end-of-block"; return -1; }

  if (zlib_huff_build(lit, lengths, nlen) < 0) { s->err = "invalid literal/lengths set"; return -1; }
  if (zlib_huff_build(dist, lengths + nlen, ndist) < 0) { s->err = "invalid distances set"; return -1; }
  return 0;
}

static int
zlib_block_dynamic(zlib_in *s, zlib_out *o)
{
  zlib_huff lit, dist;
  if (zlib_dynamic_tables(s, &lit, &dist) < 0) return -1;
  return zlib_block_codes(s, o, &lit, &dist);
}

/* One block, header included: 0 when done (*final is its BFINAL bit), -1
   when the input ends inside it (s->eof) or it is malformed (s->err) */
static int
zlib_inflate_block(zlib_in *s, zlib_out *o, int *final)
{
  int f = zlib_in_bits(s, 1); if (f < 0) return -1;
  int type = zlib_in_bits(s, 2); if (type < 0) return -1;
  *final = f;
  if (type == 0) return zlib_block_stored(s, o);
  if (type == 1) {
    zlib_huff lit, dist;
    zlib_fixed_tables(&lit, &dist);
    return zlib_block_codes(s, o, &lit, &dist);
  }
  if (type == 2) return zlib_block_dynamic(s, o);
  s->err = "invalid block type";
  return -1;
}

static int
zlib_inflate_raw(zlib_in *s, zlib_out *o)
{
  for (;;) {
    int final;
    if (zlib_inflate_block(s, o, &final) < 0) return -1;
    if (final) return 0;
  }
}

/* ------------------------------------------------------------ the wrappers */

/* window_bits as zlib spells it: 8..15 (or 0) a zlib stream, negative raw
   deflate, +16 gzip, +32 either */
#define ZLIB_WRAP_RAW  0
#define ZLIB_WRAP_ZLIB 1
#define ZLIB_WRAP_GZIP 2
#define ZLIB_WRAP_AUTO 3

static int
zlib_wrap_kind(mrb_int window_bits)
{
  if (window_bits < 0) return ZLIB_WRAP_RAW;
  if (window_bits >= 32) return ZLIB_WRAP_AUTO;
  if (window_bits >= 16) return ZLIB_WRAP_GZIP;
  return ZLIB_WRAP_ZLIB;
}

/* The offset of the deflate data after the gzip header at p, or -1 for not
   gzip, -2 for a header n does not reach the end of, -4 for a reserved
   flag bit set (RFC 1952 reserves the top three), -5 for an FHCRC that
   does not match the header */
static long
zlib_gzip_header(const unsigned char *p, size_t n)
{
  if (n < 10 || p[0] != 0x1f || p[1] != 0x8b || p[2] != 8) return -1;
  unsigned flg = p[3];
  if (flg & 0xe0) return -4;
  size_t i = 10;
  if (flg & 4) {                                    /* FEXTRA */
    if (i + 2 > n) return -2;
    size_t xlen = (size_t)p[i] | ((size_t)p[i + 1] << 8);
    i += 2 + xlen;
    if (i > n) return -2;
  }
  if (flg & 8)  { while (i < n && p[i]) i++; if (i >= n) return -2; i++; }   /* FNAME */
  if (flg & 16) { while (i < n && p[i]) i++; if (i >= n) return -2; i++; }   /* FCOMMENT */
  if (flg & 2) {                                    /* FHCRC: the low 16 bits of the header's crc32 */
    if (i + 2 > n) return -2;
    uint32_t want = (uint32_t)p[i] | ((uint32_t)p[i + 1] << 8);
    if ((zlib_crc32(0, p, i) & 0xffff) != want) return -5;
    i += 2;
  }
  return (long)i;
}

/* The faults of a gzip header that are not its being short or not gzip,
   raised as CRuby's GzipReader (gzip) or as zlib's inflate (!gzip) does */
static void
zlib_gzip_header_fault(mrb_state *mrb, long h, const unsigned char *p, int gzip)
{
  if (h == -4) {
    if (!gzip) mrb_raise(mrb, zlib_error_class(mrb, "DataError"), "unknown header flags set");
    if (p[3] & 0x20) mrb_raise(mrb, zlib_gzip_error_class(mrb, "Error"), "encrypted gzip file is not supported");
    char msg[32];
    snprintf(msg, sizeof msg, "unknown flags 0x%02x", (unsigned)(p[3] & 0xc0));
    mrb_raise(mrb, zlib_gzip_error_class(mrb, "Error"), msg);
  }
  if (h == -5) mrb_raise(mrb, zlib_error_class(mrb, "DataError"), "header crc mismatch");
}

static uint32_t
zlib_le32(const unsigned char *p)
{
  return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

/* The header at the start of the n bytes at p, for window_bits: *kind is
   what the stream turns out to be, the return the offset of the deflate
   data; -2 while n is too short to tell, -3 for a gzip header that n does
   not reach the end of the fixed part of, -1 for one that is not gzip. A
   bad zlib header raises as zlib reports it. */
static long
zlib_stream_header(mrb_state *mrb, const unsigned char *p, size_t n, mrb_int window_bits, int *kind)
{
  int k = zlib_wrap_kind(window_bits);
  if (k == ZLIB_WRAP_AUTO) {
    if (n < 2) return -2;
    k = (p[0] == 0x1f && p[1] == 0x8b) ? ZLIB_WRAP_GZIP : ZLIB_WRAP_ZLIB;
  }
  *kind = k;
  if (k == ZLIB_WRAP_ZLIB) {
    if (n < 2) return -2;
    /* CMF/FLG: the low nibble of CMF is 8 (deflate), the high one the
       window size (7 is 32 KB, the most deflate uses), and the pair is a
       multiple of 31, which is the whole of the zlib header's self-check */
    if ((p[0] & 0x0f) != 8 || ((p[0] << 8) | p[1]) % 31 != 0) {
      mrb_raise(mrb, zlib_error_class(mrb, "DataError"), "incorrect header check");
    }
    if ((p[0] >> 4) > 7) mrb_raise(mrb, zlib_error_class(mrb, "DataError"), "invalid window size");
    if (p[1] & 0x20) mrb_raise(mrb, zlib_error_class(mrb, "NeedDict"), "need dictionary");
    return 2;
  }
  if (k == ZLIB_WRAP_GZIP) {
    /* the magic once both bytes are there, then the method, the flags,
       then the rest */
    if ((n >= 2 && (p[0] != 0x1f || p[1] != 0x8b)) || (n >= 3 && p[2] != 8)) return -1;
    if (n >= 4 && (p[3] & 0xe0)) return -4;
    if (n < 10) return -3;
    return zlib_gzip_header(p, n);
  }
  return 0;
}

/* Zlib.__inflate(str, window_bits) -> [data, used, fault]: the whole stream
   at the start of str inflated in one go; used is how many bytes of str the
   stream took, header and trailer included; fault is nil, or :crc, :length
   or :nofooter for a gzip trailer that does not match, reported rather than
   raised so that GzipReader can raise it at close, as CRuby's does. The
   input ending inside the stream raises Zlib::BufError; a malformed stream
   Zlib::DataError with zlib's message; a bad gzip header
   Zlib::GzipFile::Error. */
static mrb_value
mrb_zlib_s___inflate(mrb_state *mrb, mrb_value self)
{
  mrb_value str;
  mrb_int window_bits;
  mrb_get_args(mrb, "Si", &str, &window_bits);
  const unsigned char *p = (const unsigned char *)RSTRING_PTR(str);
  size_t n = (size_t)RSTRING_LEN(str);
  int kind;
  long h = zlib_stream_header(mrb, p, n, window_bits, &kind);
  if (h == -1 || h == -3) mrb_raise(mrb, zlib_gzip_error_class(mrb, "Error"), "not in gzip format");
  zlib_gzip_header_fault(mrb, h, p, 1);
  if (h < 0) mrb_raise(mrb, zlib_error_class(mrb, "BufError"), "buffer error");
  size_t off = (size_t)h;

  zlib_in s;
  s.src = p + off; s.len = n - off; s.pos = 0;
  s.bitbuf = 0; s.bitcnt = 0; s.eof = 0; s.err = NULL;
  zlib_out o;
  zlib_out_init(&o, mrb, zlib_out_guess(n));

  if (zlib_inflate_raw(&s, &o) < 0) {
    if (s.err) mrb_raise(mrb, zlib_error_class(mrb, "DataError"), s.err);
    mrb_raise(mrb, zlib_error_class(mrb, "BufError"), "buffer error");
  }

  mrb_value data = zlib_out_finish(&o);
  const unsigned char *out = (const unsigned char *)RSTRING_PTR(data);
  size_t used = off + s.pos;
  mrb_value fault = mrb_nil_value();

  if (kind == ZLIB_WRAP_ZLIB) {
    if (s.pos + 4 > s.len) mrb_raise(mrb, zlib_error_class(mrb, "BufError"), "buffer error");
    const unsigned char *t = s.src + s.pos;
    uint32_t want = ((uint32_t)t[0] << 24) | ((uint32_t)t[1] << 16) | ((uint32_t)t[2] << 8) | (uint32_t)t[3];
    if (zlib_adler32(1, out, (size_t)o.len) != want) {
      mrb_raise(mrb, zlib_error_class(mrb, "DataError"), "incorrect data check");
    }
    used += 4;
  }
  else if (kind == ZLIB_WRAP_GZIP) {
    if (s.pos + 8 > s.len) {
      fault = mrb_symbol_value(MRB_SYM(nofooter));
      used = n;
    }
    else {
      const unsigned char *t = s.src + s.pos;
      if (zlib_crc32(0, out, (size_t)o.len) != zlib_le32(t)) fault = mrb_symbol_value(MRB_SYM(crc));
      else if ((uint32_t)o.len != zlib_le32(t + 4)) fault = mrb_symbol_value(MRB_SYM(length));
      used += 8;
    }
  }

  mrb_value result = mrb_ary_new_capa(mrb, 3);
  mrb_ary_push(mrb, result, data);
  mrb_ary_push(mrb, result, mrb_int_value(mrb, (mrb_int)used));
  mrb_ary_push(mrb, result, fault);
  return result;
}

/* Zlib.__stream_header(str, window_bits) -> [kind, offset] or nil: the
   header at the start of str, kind :raw, :zlib or :gzip and offset where
   the deflate data starts; nil while str is too short to tell. A bad one
   raises Zlib::DataError, as zlib's inflate does for a wrong gzip magic
   too ("incorrect header check"). */
static mrb_value
mrb_zlib_s___stream_header(mrb_state *mrb, mrb_value self)
{
  mrb_value str;
  mrb_int window_bits;
  mrb_get_args(mrb, "Si", &str, &window_bits);
  int kind;
  const unsigned char *p = (const unsigned char *)RSTRING_PTR(str);
  long off = zlib_stream_header(mrb, p, (size_t)RSTRING_LEN(str), window_bits, &kind);
  if (off == -1) mrb_raise(mrb, zlib_error_class(mrb, "DataError"), "incorrect header check");
  zlib_gzip_header_fault(mrb, off, p, 0);
  if (off < 0) return mrb_nil_value();
  mrb_sym name = kind == ZLIB_WRAP_RAW ? MRB_SYM(raw) : kind == ZLIB_WRAP_ZLIB ? MRB_SYM(zlib) : MRB_SYM(gzip);
  mrb_value result = mrb_ary_new_capa(mrb, 2);
  mrb_ary_push(mrb, result, mrb_symbol_value(name));
  mrb_ary_push(mrb, result, mrb_int_value(mrb, (mrb_int)off));
  return result;
}

/* The bit of the input the reader is at */
static size_t
zlib_in_bit(const zlib_in *s)
{
  return s->pos * 8 - (size_t)s->bitcnt;
}

static void
zlib_in_seek(zlib_in *s, size_t bit)
{
  s->pos = bit / 8; s->bitbuf = 0; s->bitcnt = 0;
  if (bit % 8) zlib_in_bits(s, (int)(bit % 8));
}

/* A stored block as far as the input has it, from the bit *go when that
   is inside its bytes. When the input ends first, *go is where the next
   bytes of the block go on from. */
static int
zlib_part_stored(zlib_in *s, zlib_out *o, size_t *go)
{
  s->bitbuf = 0; s->bitcnt = 0;              /* a stored block starts byte-aligned */
  if (s->pos + 4 > s->len) { s->eof = 1; return -1; }
  size_t len  = (size_t)s->src[s->pos] | ((size_t)s->src[s->pos + 1] << 8);
  size_t nlen = (size_t)s->src[s->pos + 2] | ((size_t)s->src[s->pos + 3] << 8);
  if ((len ^ 0xffff) != nlen) { s->err = "invalid stored block lengths"; return -1; }
  size_t data = s->pos + 4;
  size_t from = *go ? *go / 8 : data;
  if (from < data || from > data + len || from > s->len) { s->err = "invalid stored block lengths"; return -1; }
  size_t left = data + len - from;
  size_t n = s->len - from < left ? s->len - from : left;
  if (n) zlib_out_write(o, s->src + from, n);
  s->pos = from + n;
  if (n < left) { *go = s->pos * 8; s->eof = 1; return -1; }
  return 0;
}

/* Zlib.__inflate_blocks(str, bit, go, window) -> [out, at, go, done]: the
   deflate blocks in str from the block at bit position bit (0..7, in the
   first byte), or from bit position go inside that block when an earlier
   call stopped there, with window (the output so far, its last 32 KB at
   most) as the history back-references reach into. The output is as far
   as the input goes: out is the new bytes; at the bit the block the input
   ended inside starts at (past the final block, the bit after it), whose
   header is read again next time; go the bit inside it to go on from, 0
   for its start (the input ended in the header, or at a block boundary);
   done whether the final block ended. A malformed block raises
   Zlib::DataError. */
static mrb_value
mrb_zlib_s___inflate_blocks(mrb_state *mrb, mrb_value self)
{
  mrb_value str, window;
  mrb_int bit, go;
  mrb_get_args(mrb, "SiiS", &str, &bit, &go, &window);
  const unsigned char *p = (const unsigned char *)RSTRING_PTR(str);
  size_t n = (size_t)RSTRING_LEN(str);
  mrb_int wlen = RSTRING_LEN(window);
  if (bit < 0 || bit > 7) mrb_raisef(mrb, E_ARGUMENT_ERROR, "bit position %i out of 0..7", bit);
  if (go < 0 || (size_t)go > n * 8) mrb_raisef(mrb, E_ARGUMENT_ERROR, "resume position %i out of the input", go);

  zlib_in s;
  s.src = p; s.len = n; s.pos = 0;
  s.bitbuf = 0; s.bitcnt = 0; s.eof = 0; s.err = NULL;
  zlib_out o;
  zlib_out_init(&o, mrb, wlen + zlib_out_guess(n));
  zlib_out_write(&o, (const unsigned char *)RSTRING_PTR(window), (size_t)wlen);

  size_t at = (size_t)bit, resume = (size_t)go;
  int done = 0;
  if (n > 0) {
    zlib_in_seek(&s, at);
    for (;;) {
      at = zlib_in_bit(&s);
      int final = zlib_in_bits(&s, 1); if (final < 0) break;
      int type  = zlib_in_bits(&s, 2); if (type  < 0) break;
      int rc;
      if (type == 0) rc = zlib_part_stored(&s, &o, &resume);
      else if (type == 3) { s.err = "invalid block type"; break; }
      else {
        zlib_huff lit, dist;
        if (type == 1) zlib_fixed_tables(&lit, &dist);
        else if (zlib_dynamic_tables(&s, &lit, &dist) < 0) break;
        if (resume) zlib_in_seek(&s, resume);
        for (;;) {
          zlib_in before = s;
          rc = zlib_block_code(&s, &o, &lit, &dist);
          if (rc < 0 && s.eof) resume = zlib_in_bit(&before);   /* the symbol the input ends in, next time */
          if (rc) break;
        }
        if (rc > 0) rc = 0;
      }
      if (rc < 0) break;
      resume = 0;
      if (final) { done = 1; at = zlib_in_bit(&s); break; }
    }
    if (s.err) mrb_raise(mrb, zlib_error_class(mrb, "DataError"), s.err);
  }
  mrb_value out = mrb_str_new(mrb, (const char *)ZLIB_OUT_PTR(&o) + wlen, (size_t)(o.len - wlen));
  RSTR_ENCODING_SET(mrb_str_ptr(out), MRB_STR_ENCODING_BINARY);
  mrb_value result = mrb_ary_new_capa(mrb, 4);
  mrb_ary_push(mrb, result, out);
  mrb_ary_push(mrb, result, mrb_int_value(mrb, (mrb_int)at));
  mrb_ary_push(mrb, result, mrb_int_value(mrb, (mrb_int)resume));
  mrb_ary_push(mrb, result, mrb_bool_value(done));
  return result;
}

/* ----------------------------------------------------------------- deflate */

/* Bit writer, low-order first, matching the reader above. Fewer than 32
   bits wait in the buffer between calls, so a whole match (31 bits at
   most) fits in one call, and whole bytes leave four at a time. */
typedef struct { zlib_out *o; uint64_t buf; int cnt; } zlib_bw;

static void
zlib_bw_put(zlib_bw *w, uint64_t value, int nbits)
{
  w->buf |= value << w->cnt;
  w->cnt += nbits;
  if (w->cnt >= 32) {
    zlib_out *o = w->o;
    zlib_out_reserve(o, 4);
    unsigned char *p = ZLIB_OUT_PTR(o) + o->len;
    p[0] = (unsigned char)w->buf;
    p[1] = (unsigned char)(w->buf >> 8);
    p[2] = (unsigned char)(w->buf >> 16);
    p[3] = (unsigned char)(w->buf >> 24);
    o->len += 4;
    w->buf >>= 32;
    w->cnt -= 32;
  }
}

/* Writes out the bits still waiting, the last byte padded with zeros */
static void
zlib_bw_flush(zlib_bw *w)
{
  while (w->cnt > 0) {
    zlib_out_byte(w->o, (unsigned char)(w->buf & 0xff));
    w->buf >>= 8;
    w->cnt -= 8;
  }
  w->buf = 0; w->cnt = 0;
}

/* The fixed literal/length code of RFC 1951 3.2.6, one entry per symbol:
   the length of the code in the top four bits, and below them the code
   with its bits in reverse order, because Huffman codes go out
   most-significant bit first, the one place DEFLATE reverses its bit order.
     symbols   0-143: 8 bits, codes 0x30-0xbf
     symbols 144-255: 9 bits, codes 0x190-0x1ff
     symbols 256-279: 7 bits, codes 0x00-0x17
     symbols 280-287: 8 bits, codes 0xc0-0xc7 */
static const unsigned short zlib_fixed_lit_code[288] = {
  0x800c, 0x808c, 0x804c, 0x80cc, 0x802c, 0x80ac, 0x806c, 0x80ec, 0x801c, 0x809c,
  0x805c, 0x80dc, 0x803c, 0x80bc, 0x807c, 0x80fc, 0x8002, 0x8082, 0x8042, 0x80c2,
  0x8022, 0x80a2, 0x8062, 0x80e2, 0x8012, 0x8092, 0x8052, 0x80d2, 0x8032, 0x80b2,
  0x8072, 0x80f2, 0x800a, 0x808a, 0x804a, 0x80ca, 0x802a, 0x80aa, 0x806a, 0x80ea,
  0x801a, 0x809a, 0x805a, 0x80da, 0x803a, 0x80ba, 0x807a, 0x80fa, 0x8006, 0x8086,
  0x8046, 0x80c6, 0x8026, 0x80a6, 0x8066, 0x80e6, 0x8016, 0x8096, 0x8056, 0x80d6,
  0x8036, 0x80b6, 0x8076, 0x80f6, 0x800e, 0x808e, 0x804e, 0x80ce, 0x802e, 0x80ae,
  0x806e, 0x80ee, 0x801e, 0x809e, 0x805e, 0x80de, 0x803e, 0x80be, 0x807e, 0x80fe,
  0x8001, 0x8081, 0x8041, 0x80c1, 0x8021, 0x80a1, 0x8061, 0x80e1, 0x8011, 0x8091,
  0x8051, 0x80d1, 0x8031, 0x80b1, 0x8071, 0x80f1, 0x8009, 0x8089, 0x8049, 0x80c9,
  0x8029, 0x80a9, 0x8069, 0x80e9, 0x8019, 0x8099, 0x8059, 0x80d9, 0x8039, 0x80b9,
  0x8079, 0x80f9, 0x8005, 0x8085, 0x8045, 0x80c5, 0x8025, 0x80a5, 0x8065, 0x80e5,
  0x8015, 0x8095, 0x8055, 0x80d5, 0x8035, 0x80b5, 0x8075, 0x80f5, 0x800d, 0x808d,
  0x804d, 0x80cd, 0x802d, 0x80ad, 0x806d, 0x80ed, 0x801d, 0x809d, 0x805d, 0x80dd,
  0x803d, 0x80bd, 0x807d, 0x80fd, 0x9013, 0x9113, 0x9093, 0x9193, 0x9053, 0x9153,
  0x90d3, 0x91d3, 0x9033, 0x9133, 0x90b3, 0x91b3, 0x9073, 0x9173, 0x90f3, 0x91f3,
  0x900b, 0x910b, 0x908b, 0x918b, 0x904b, 0x914b, 0x90cb, 0x91cb, 0x902b, 0x912b,
  0x90ab, 0x91ab, 0x906b, 0x916b, 0x90eb, 0x91eb, 0x901b, 0x911b, 0x909b, 0x919b,
  0x905b, 0x915b, 0x90db, 0x91db, 0x903b, 0x913b, 0x90bb, 0x91bb, 0x907b, 0x917b,
  0x90fb, 0x91fb, 0x9007, 0x9107, 0x9087, 0x9187, 0x9047, 0x9147, 0x90c7, 0x91c7,
  0x9027, 0x9127, 0x90a7, 0x91a7, 0x9067, 0x9167, 0x90e7, 0x91e7, 0x9017, 0x9117,
  0x9097, 0x9197, 0x9057, 0x9157, 0x90d7, 0x91d7, 0x9037, 0x9137, 0x90b7, 0x91b7,
  0x9077, 0x9177, 0x90f7, 0x91f7, 0x900f, 0x910f, 0x908f, 0x918f, 0x904f, 0x914f,
  0x90cf, 0x91cf, 0x902f, 0x912f, 0x90af, 0x91af, 0x906f, 0x916f, 0x90ef, 0x91ef,
  0x901f, 0x911f, 0x909f, 0x919f, 0x905f, 0x915f, 0x90df, 0x91df, 0x903f, 0x913f,
  0x90bf, 0x91bf, 0x907f, 0x917f, 0x90ff, 0x91ff, 0x7000, 0x7040, 0x7020, 0x7060,
  0x7010, 0x7050, 0x7030, 0x7070, 0x7008, 0x7048, 0x7028, 0x7068, 0x7018, 0x7058,
  0x7038, 0x7078, 0x7004, 0x7044, 0x7024, 0x7064, 0x7014, 0x7054, 0x7034, 0x7074,
  0x8003, 0x8083, 0x8043, 0x80c3, 0x8023, 0x80a3, 0x8063, 0x80e3
};

/* The fixed distance code: each of the 30 symbols is its own number in
   five bits, here with the bits reversed */
static const unsigned char zlib_fixed_dist_code[30] = {
   0, 16,  8, 24,  4, 20, 12, 28,  2, 18, 10, 26,  6, 22, 14,
  30,  1, 17,  9, 25,  5, 21, 13, 29,  3, 19, 11, 27,  7, 23
};

/* A literal byte, or the end of the block (256), in the fixed code */
static void
zlib_emit_lit(zlib_bw *w, unsigned sym)
{
  unsigned c = zlib_fixed_lit_code[sym];
  zlib_bw_put(w, c & 0xfff, (int)(c >> 12));
}

/* The index of the top bit set in x, x > 0 */
static int
zlib_top_bit(uint64_t x)
{
  int top = 0;
  while (x >>= 1) top++;
  return top;
}

/* The length symbol (0-28) of a match length of 3-258. Lengths 3-10 have
   a symbol each; after them every four symbols cover twice the lengths of
   the four before, so the top bit of len - 3 picks the group and the two
   bits under it the symbol. 258 has a symbol of its own. */
static int
zlib_len_sym(size_t len)
{
  uint64_t x = (uint64_t)len - 3;
  if (x < 8) return (int)x;
  if (len == 258) return 28;
  int top = zlib_top_bit(x);
  return 4 * (top - 1) + (int)((x >> (top - 2)) & 3);
}

/* The distance symbol (0-29) of a distance of 1-32768. Distances 1-4 have
   a symbol each; after them every two symbols cover twice the distances of
   the two before, so the top bit of d - 1 picks the pair and the bit under
   it the symbol. */
static int
zlib_dist_sym(size_t d)
{
  uint64_t x = (uint64_t)d - 1;
  if (x < 4) return (int)x;
  int top = zlib_top_bit(x);
  return 2 * top + (int)((x >> (top - 1)) & 1);
}

/* One match as one call to the writer: the length code, its extra bits,
   the distance code and its extra bits, 31 bits at most */
static void
zlib_emit_match(zlib_bw *w, size_t len, size_t dist)
{
  int ls = zlib_len_sym(len), ds = zlib_dist_sym(dist);
  unsigned c = zlib_fixed_lit_code[257 + ls];
  int nbits = (int)(c >> 12);
  uint64_t bits = c & 0xfff;
  bits |= (uint64_t)(len - ZLIB_LEN_BASE[ls]) << nbits;
  nbits += ZLIB_LEN_EXTRA[ls];
  bits |= (uint64_t)zlib_fixed_dist_code[ds] << nbits;
  nbits += 5;
  bits |= (uint64_t)(dist - ZLIB_DIST_BASE[ds]) << nbits;
  nbits += ZLIB_DIST_EXTRA[ds];
  zlib_bw_put(w, bits, nbits);
}

#define ZLIB_HASH_BITS       15
#define ZLIB_HASH_SIZE       (1 << ZLIB_HASH_BITS)
#define ZLIB_SMALL_LIMIT     4096
#define ZLIB_SMALL_HASH_BITS 10
#define ZLIB_SMALL_HASH_SIZE (1 << ZLIB_SMALL_HASH_BITS)
#define ZLIB_MIN_MATCH 3
#define ZLIB_MAX_MATCH 258
#define ZLIB_WINDOW    32768
/* The length of the chain table for a long input. Twice the window: the
   entry a position takes over is then never one the search can still
   reach, and the index is the low 16 bits of the position. */
#define ZLIB_RING      (2 * ZLIB_WINDOW)

static unsigned
zlib_hash3(const unsigned char *p, int bits)
{
  uint32_t v = (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16);
  return (unsigned)((v * 0x1e35a7bdU) >> (32 - bits));
}

static size_t
zlib_match_len(const unsigned char *a, const unsigned char *b, size_t limit)
{
  size_t l = 0;
  while (l + 8 <= limit && memcmp(a + l, b + l, 8) == 0) l += 8;
  while (l < limit && a[l] == b[l]) l++;
  return l;
}

/* The search parameters of levels 1..9, {max_chain, good_len, nice_len},
   after zlib's configuration table: level 1 favors speed, 6 balances
   speed and ratio, 9 searches deeply up to the longest match */
static const unsigned short zlib_cfg[9][3] = {
  {   8,  4,  16 },
  {  12,  6,  24 },
  {  16,  8,  32 },
  {  24, 16,  48 },
  {  32, 24,  64 },
  {  64, 48, 128 },
  { 128, 48, 128 },
  { 256, 64, 258 },
  { 256, 64, 258 },
};

/* Greedy LZ77 over a hash chain, emitted as the body of one fixed-Huffman
   block (the end-of-block code included). The chain depth and the cutoffs
   are what `level` buys: more candidates examined per position, the same
   format either way.

   `prev` is a ring of entries, not an entry per input byte, and `mask`
   turns a position into its entry. The search follows a chain only from a
   position at most ZLIB_WINDOW behind the one it is at, and the position
   that takes over that entry is ZLIB_RING further on, which the search
   has not reached: an entry is never read once overwritten. An input that
   fits the ring has an entry per byte, and its mask is all ones. */
static void
zlib_deflate_body(zlib_bw *w, const unsigned char *p, size_t n, mrb_int level,
                  int32_t *head, int32_t *prev, int hash_bits, size_t mask)
{
  /* Z_DEFAULT_COMPRESSION is -1 and means level 6 */
  if (level < 1) level = 6;
  if (level > 9) level = 9;
  int depth = (int)zlib_cfg[level - 1][0];
  size_t good_len = (size_t)zlib_cfg[level - 1][1];
  size_t nice_len = (size_t)zlib_cfg[level - 1][2];

  size_t i = 0;
  while (i < n) {
    size_t best_len = ZLIB_MIN_MATCH - 1, best_dist = 0;
    if (i + ZLIB_MIN_MATCH <= n) {
      unsigned h = zlib_hash3(p + i, hash_bits);
      int32_t cand = head[h];
      int tries = depth;
      size_t limit = n - i;
      if (limit > ZLIB_MAX_MATCH) limit = ZLIB_MAX_MATCH;
      while (cand >= 0 && tries-- > 0) {
        size_t d = i - (size_t)cand;
        if (d > ZLIB_WINDOW) break;              /* chains are newest first */
        const unsigned char *a = p + (size_t)cand, *b = p + i;
        /* A candidate replaces the best match only by being longer, so it
           has to agree with the input one byte past the best match, the
           byte before it, and at offset 0. Both indices are inside the
           input: best_len starts at 2 < 3 <= limit, and a match of limit
           bytes ends the search. */
        if (a[best_len] != b[best_len] || a[best_len - 1] != b[best_len - 1] || a[0] != b[0]) {
          cand = prev[cand & mask];
          continue;
        }
        size_t l = zlib_match_len(a, b, limit);
        if (l > best_len) {
          size_t prev_best = best_len;
          best_len = l;
          best_dist = d;
          if (l >= nice_len || l == limit) break;
          if (prev_best < good_len && l >= good_len) tries >>= 2;
        }
        cand = prev[cand & mask];
      }
    }

    size_t advance = best_dist ? best_len : 1;
    if (best_dist) zlib_emit_match(w, best_len, best_dist);
    else           zlib_emit_lit(w, p[i]);
    /* Every position the match covered still enters the chain: skipping
       them is what makes a later match miss the only copy it had */
    for (size_t k = i; k < i + advance && k + ZLIB_MIN_MATCH <= n; k++) {
      unsigned h = zlib_hash3(p + k, hash_bits);
      prev[k & mask] = head[h];
      head[h] = (int32_t)k;
    }
    i += advance;
  }
  zlib_emit_lit(w, 256);   /* end of block */
}

/* The n bytes at p as stored blocks (BTYPE 00, up to 65535 bytes each),
   BFINAL set on the last when final */
static void
zlib_deflate_stored(zlib_bw *w, const unsigned char *p, size_t n, int final)
{
  size_t off = 0;
  do {
    size_t chunk = n - off;
    if (chunk > 65535) chunk = 65535;
    int last = (off + chunk == n) ? final : 0;
    zlib_bw_put(w, last ? 1 : 0, 1);   /* BFINAL */
    zlib_bw_put(w, 0, 2);               /* BTYPE 00: stored */
    zlib_bw_flush(w);                   /* LEN and NLEN start on a byte */
    unsigned len = (unsigned)chunk, nlen = len ^ 0xffffu;
    unsigned char hdr[4];
    hdr[0] = (unsigned char)(len & 0xffu);
    hdr[1] = (unsigned char)((len >> 8) & 0xffu);
    hdr[2] = (unsigned char)(nlen & 0xffu);
    hdr[3] = (unsigned char)((nlen >> 8) & 0xffu);
    zlib_out_write(w->o, hdr, 4);
    if (chunk) zlib_out_write(w->o, p + off, chunk);
    off += chunk;
  } while (off < n);
}

/* A small input (under ZLIB_SMALL_LIMIT bytes) searches with a 10-bit hash
   table and a chain entry per byte on the C stack, 20 KB, instead of the
   128 KB table of a long one */
static void
zlib_deflate_small(zlib_bw *w, const unsigned char *p, size_t n, mrb_int level)
{
  int32_t head[ZLIB_SMALL_HASH_SIZE];
  int32_t prev[ZLIB_SMALL_LIMIT];
  memset(head, 0xff, sizeof(head));
  zlib_deflate_body(w, p, n, level, head, prev, ZLIB_SMALL_HASH_BITS, ~(size_t)0);
}

/* The n bytes at p as stored blocks when level is 0, or one fixed-Huffman
   block otherwise, BFINAL set when final. The bits of the block's end wait
   in w. The tables of a long input live in a String of mruby's heap, held
   in a C local, so a raise leaks nothing. */
static void
zlib_deflate_block_into(mrb_state *mrb, zlib_bw *w, const unsigned char *p, size_t n, mrb_int level, int final)
{
  if (level == 0) {
    zlib_deflate_stored(w, p, n, final);
    return;
  }
  zlib_bw_put(w, final ? 1 : 0, 1);   /* BFINAL */
  zlib_bw_put(w, 1, 2);               /* BTYPE 01: fixed Huffman */
  if (n < ZLIB_MIN_MATCH) {
    for (size_t i = 0; i < n; i++) zlib_emit_lit(w, p[i]);
    zlib_emit_lit(w, 256);
    return;
  }
  if (n < ZLIB_SMALL_LIMIT) {
    zlib_deflate_small(w, p, n, level);
    return;
  }
  size_t ring = n < ZLIB_RING ? n : ZLIB_RING;
  mrb_value tables = mrb_str_new_capa(mrb, (mrb_int)(sizeof(int32_t) * (ZLIB_HASH_SIZE + ring)));
  int32_t *head = (int32_t *)RSTRING_PTR(tables);
  int32_t *prev = head + ZLIB_HASH_SIZE;
  memset(head, 0xff, sizeof(int32_t) * ZLIB_HASH_SIZE);
  if (n <= ZLIB_RING) zlib_deflate_body(w, p, n, level, head, prev, ZLIB_HASH_BITS, ~(size_t)0);
  else                zlib_deflate_body(w, p, n, level, head, prev, ZLIB_HASH_BITS, ZLIB_RING - 1);
  (void)tables;
}

/* Zlib.__deflate_block(str, level, final) -> String: one deflate block
   holding the whole of str (stored blocks at level 0), byte aligned. With
   final, BFINAL is set and the last byte padded; without it, the block is
   followed by the empty stored block zlib writes for a SYNC_FLUSH (three
   zero bits, padding, 00 00 ff ff), so the next block starts on a byte,
   and an empty str writes that marker alone. The Ruby side writes the
   zlib or gzip header before the first block and the checksum trailer
   after the final one. */
static mrb_value
mrb_zlib_s___deflate_block(mrb_state *mrb, mrb_value self)
{
  mrb_value str;
  mrb_int level;
  mrb_bool final;
  mrb_get_args(mrb, "Sib", &str, &level, &final);
  const unsigned char *p = (const unsigned char *)RSTRING_PTR(str);
  size_t n = (size_t)RSTRING_LEN(str);

  zlib_out o;
  zlib_out_init(&o, mrb, (mrb_int)(n / 2 + 16));
  zlib_bw w;
  w.o = &o; w.buf = 0; w.cnt = 0;
  if (n > 0 || final) zlib_deflate_block_into(mrb, &w, p, n, level, final);
  if (!final) {
    zlib_bw_put(&w, 0, 3);   /* an empty stored block: BFINAL 0, BTYPE 00 */
    zlib_bw_flush(&w);
    static const unsigned char sync[4] = { 0x00, 0x00, 0xff, 0xff };
    zlib_out_write(&o, sync, 4);
  }
  else zlib_bw_flush(&w);
  return zlib_out_finish(&o);
}

void
mrb_picoruby_zlib_gem_init(mrb_state *mrb)
{
  struct RClass *zlib = mrb_define_module_id(mrb, MRB_SYM(Zlib));
  mrb_define_module_function_id(mrb, zlib, MRB_SYM(crc32), mrb_zlib_s_crc32, MRB_ARGS_OPT(2));
  mrb_define_module_function_id(mrb, zlib, MRB_SYM(adler32), mrb_zlib_s_adler32, MRB_ARGS_OPT(2));
  mrb_define_module_function_id(mrb, zlib, MRB_SYM(crc_table), mrb_zlib_s_crc_table, MRB_ARGS_NONE());
  mrb_define_module_function_id(mrb, zlib, MRB_SYM(__inflate), mrb_zlib_s___inflate, MRB_ARGS_REQ(2));
  mrb_define_module_function_id(mrb, zlib, MRB_SYM(__stream_header), mrb_zlib_s___stream_header, MRB_ARGS_REQ(2));
  mrb_define_module_function_id(mrb, zlib, MRB_SYM(__inflate_blocks), mrb_zlib_s___inflate_blocks, MRB_ARGS_REQ(4));
  mrb_define_module_function_id(mrb, zlib, MRB_SYM(__deflate_block), mrb_zlib_s___deflate_block, MRB_ARGS_REQ(3));
}

void
mrb_picoruby_zlib_gem_final(mrb_state *mrb)
{
}
