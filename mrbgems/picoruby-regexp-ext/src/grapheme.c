/*
 * grapheme.c -- the end of an extended grapheme cluster (UAX #29), for
 * \X of picoruby-regexp.
 *
 * grapheme_end() scans forward from the first character of a cluster
 * and stops at the first boundary the rules GB3 to GB999 put there. The
 * property of a codepoint comes from grapheme_table.h, which
 * tools/gen_tables.rb generates from the Unicode Character Database.
 *
 * A byte that does not start a valid UTF-8 sequence is a cluster of its
 * own. CRuby raises ArgumentError on such a string instead.
 */
#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

#include "grapheme.h"
#include "grapheme_table.h"

/* the property byte (see tools/gen_tables.rb) */
#define GCB_MASK  0x0f
#define GCB_OTHER 0
#define GCB_CR    1
#define GCB_LF    2
#define GCB_CONTROL 3
#define GCB_EXTEND  4
#define GCB_ZWJ     5
#define GCB_RI      6
#define GCB_PREPEND 7
#define GCB_SPACINGMARK 8
#define GCB_L     9
#define GCB_V     10
#define GCB_T     11
#define GCB_LV    12
#define GCB_LVT   13
#define EXT_PICT  0x10
#define INCB_MASK 0x60
#define INCB_LINKER    0x20
#define INCB_CONSONANT 0x40
#define INCB_EXTEND    0x60

static uint8_t
property(uint32_t c)
{
  int lo = 0, hi = GRAPHEME_NRANGES - 1;
  while (lo <= hi) {
    int mid = lo + (hi - lo) / 2;
    uint32_t first = grapheme_ranges[mid][0];
    uint32_t last = grapheme_ranges[mid][1] >> 8;
    if (c < first) hi = mid - 1;
    else if (last < c) lo = mid + 1;
    else return (uint8_t)(grapheme_ranges[mid][1] & 0xff);
  }
  return 0;
}

/* The codepoint at s[pos] and its width. An invalid sequence is one
 * byte with no property (0xFFFFFFFF). pos < len. */
static uint32_t
decode(const uint8_t *s, size_t len, size_t pos, size_t *w)
{
  uint32_t b = s[pos];
  int more;
  uint32_t c, min;
  if (b < 0x80) { *w = 1; return b; }
  if (0xc2 <= b && b <= 0xdf) { more = 1; c = b & 0x1f; min = 0x80; }
  else if (0xe0 <= b && b <= 0xef) { more = 2; c = b & 0x0f; min = 0x800; }
  else if (0xf0 <= b && b <= 0xf4) { more = 3; c = b & 0x07; min = 0x10000; }
  else { *w = 1; return 0xffffffffu; }
  if (len - pos <= (size_t)more) { *w = 1; return 0xffffffffu; }
  for (int k = 1; k <= more; k++) {
    uint32_t t = s[pos + (size_t)k];
    if ((t & 0xc0) != 0x80) { *w = 1; return 0xffffffffu; }
    c = (c << 6) | (t & 0x3f);
  }
  if (c < min || 0x10ffff < c || (0xd800 <= c && c <= 0xdfff)) {
    *w = 1;
    return 0xffffffffu;
  }
  *w = (size_t)more + 1;
  return c;
}

size_t
grapheme_end(const uint8_t *s, size_t len, size_t pos, bool bytes)
{
  if (bytes) {
    /* by byte, only CR LF is longer than one unit */
    if (s[pos] == '\r' && pos + 1 < len && s[pos + 1] == '\n') return pos + 2;
    return pos + 1;
  }
  size_t w;
  uint32_t c = decode(s, len, pos, &w);
  if (c == 0xffffffffu) return pos + 1;
  uint8_t prev = property(c);
  /* GB11: ExtPict Extend* ZWJ x ExtPict */
  bool pict = (prev & EXT_PICT) != 0;   /* ExtPict Extend* so far */
  bool pict_zwj = false;
  /* GB12, GB13: regional indicators pair up */
  int ri = (prev & GCB_MASK) == GCB_RI ? 1 : 0;
  /* GB9c: Consonant [Extend Linker]* Linker [Extend Linker]* x Consonant */
  bool conso = (prev & INCB_MASK) == INCB_CONSONANT;
  bool linked = false;
  pos += w;
  while (pos < len) {
    uint32_t d = decode(s, len, pos, &w);
    if (d == 0xffffffffu) break;
    uint8_t cur = property(d);
    int a = prev & GCB_MASK, b = cur & GCB_MASK;
    bool join;
    if (a == GCB_CR && b == GCB_LF) join = true;                         /* GB3 */
    else if (a == GCB_CR || a == GCB_LF || a == GCB_CONTROL) join = false;  /* GB4 */
    else if (b == GCB_CR || b == GCB_LF || b == GCB_CONTROL) join = false;  /* GB5 */
    else if (a == GCB_L && (b == GCB_L || b == GCB_V || b == GCB_LV || b == GCB_LVT))
      join = true;                                                       /* GB6 */
    else if ((a == GCB_LV || a == GCB_V) && (b == GCB_V || b == GCB_T))
      join = true;                                                       /* GB7 */
    else if ((a == GCB_LVT || a == GCB_T) && b == GCB_T) join = true;    /* GB8 */
    else if (b == GCB_EXTEND || b == GCB_ZWJ) join = true;               /* GB9 */
    else if (b == GCB_SPACINGMARK) join = true;                          /* GB9a */
    else if (a == GCB_PREPEND) join = true;                              /* GB9b */
    else if (linked && (cur & INCB_MASK) == INCB_CONSONANT) join = true; /* GB9c */
    else if (pict_zwj && (cur & EXT_PICT)) join = true;                  /* GB11 */
    else if (ri == 1 && b == GCB_RI) join = true;                        /* GB12, GB13 */
    else join = false;                                                   /* GB999 */
    if (!join) break;

    /* the state the next pair reads */
    uint8_t incb = cur & INCB_MASK;
    if (incb == INCB_CONSONANT) { conso = true; linked = false; }
    else if (conso && incb == INCB_LINKER) linked = true;
    else if (conso && incb == INCB_EXTEND) { /* keeps the state */ }
    else { conso = false; linked = false; }

    /* pict: an ExtPict and then only Extend; pict_zwj: that and a ZWJ */
    if (cur & EXT_PICT) { pict = true; pict_zwj = false; }
    else if (b == GCB_EXTEND) pict_zwj = false;
    else if (b == GCB_ZWJ) { pict_zwj = pict; pict = false; }
    else { pict = false; pict_zwj = false; }

    ri = b == GCB_RI ? ri + 1 : 0;
    prev = cur;
    pos += w;
  }
  return pos;
}
