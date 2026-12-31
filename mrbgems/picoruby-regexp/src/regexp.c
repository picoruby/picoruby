/* picoruby-regexp: Regexp and MatchData on a Pike VM regex engine.
 *
 * The engine (lib/regex_engine.c, a Pike VM) compiles a pattern to a
 * position-independent uint32_t program and matches in O(input x
 * program) time with no recursion and no allocation. This file holds
 * what both VM bindings share: option letters, UTF-8 offset
 * conversion and the inspect/to_s spelling. The VM binding included
 * at the end supplies regex_malloc, regex_realloc and regex_free,
 * which the engine's compiler calls, and owns the objects.
 *
 * Offsets: the engine reports byte offsets; Ruby's MatchData#begin,
 * #end, Regexp#=~ and the pos argument of match are character
 * offsets. The bindings convert at the boundary with the two helpers
 * below, so a UTF-8 subject behaves as in CRuby.
 */
#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include <stdbool.h>

#include "regex_engine.h"

/* Ruby option bits (Regexp::IGNORECASE and friends) */
#define PICORB_RX_IGNORECASE 1
#define PICORB_RX_EXTENDED   2
#define PICORB_RX_MULTILINE  4
#define PICORB_RX_FIXEDENCODING 16
#define PICORB_RX_NOENCODING    32
#define PICORB_RX_ALL (PICORB_RX_IGNORECASE | PICORB_RX_EXTENDED | PICORB_RX_MULTILINE | \
                       PICORB_RX_FIXEDENCODING | PICORB_RX_NOENCODING)
/* the options that change how a pattern reads */
#define PICORB_RX_SYNTAX (PICORB_RX_IGNORECASE | PICORB_RX_EXTENDED | PICORB_RX_MULTILINE)

/* Option letters -> Ruby option bits. Returns -1 on a letter that is
 * not an option. The encoding letters of a literal arrive here too:
 * n is NOENCODING and e, s, u are FIXEDENCODING, as CRuby records
 * them; text is UTF-8 either way. */
static int
picorb_rx_options_from_letters(const char *s, size_t len)
{
  int options = 0;
  for (size_t i = 0; i < len; i++) {
    switch (s[i]) {
    case 'i': options |= PICORB_RX_IGNORECASE; break;
    case 'x': options |= PICORB_RX_EXTENDED; break;
    case 'm': options |= PICORB_RX_MULTILINE; break;
    case 'n': options |= PICORB_RX_NOENCODING; break;
    case 'e': case 's': case 'u': options |= PICORB_RX_FIXEDENCODING; break;
    default: return -1;
    }
  }
  return options;
}

/* Ruby option bits -> engine flags. Ruby's m is the engine's DOTALL. */
static int
picorb_rx_engine_flags(int options)
{
  int flags = 0;
  if (options & PICORB_RX_IGNORECASE) flags |= (int)REGEX_ICASE;
  if (options & PICORB_RX_MULTILINE) flags |= (int)REGEX_DOTALL;
  if (options & PICORB_RX_EXTENDED) flags |= (int)REGEX_EXTENDED;
  if (options & PICORB_RX_NOENCODING) flags |= (int)REGEX_BYTES;
  return flags;
}

/* How a match reads its subject, decided once per match from the
 * program's flags (regex_prog_flags) and the subject: CHARS reads UTF-8
 * characters and reports character offsets, BYTES reads one byte per
 * unit and reports byte offsets, and the two negative answers are the
 * pairings CRuby refuses with Encoding::CompatibilityError. A pattern
 * that spelled nothing past 0x7F reads the same either way, so it takes
 * the subject's reading; one that did can only be read as it was
 * compiled, so a subject of the other kind holding a byte past 0x7F is
 * refused. subject_high is read only when the program has
 * REGEX_HAS_HIGH, so a caller may compute it lazily. */
enum {
  PICORB_RX_CHARS = 0,
  PICORB_RX_BYTES = 1,
  PICORB_RX_BINARY_REGEXP_UTF8_STRING = -1,
  PICORB_RX_UTF8_REGEXP_BINARY_STRING = -2
};

static int
picorb_rx_mode(int prog_flags, bool subject_binary, bool subject_high)
{
  if (!(prog_flags & (int)REGEX_HAS_HIGH)) return subject_binary ? PICORB_RX_BYTES : PICORB_RX_CHARS;
  if (prog_flags & (int)REGEX_BYTES) {
    if (subject_binary || !subject_high) return PICORB_RX_BYTES;
    return PICORB_RX_BINARY_REGEXP_UTF8_STRING;
  }
  if (!subject_binary) return PICORB_RX_CHARS;
  return subject_high ? PICORB_RX_UTF8_REGEXP_BINARY_STRING : PICORB_RX_BYTES;
}

/* CRuby's message for a refused pairing */
static const char *
picorb_rx_mode_error(int mode)
{
  return mode == PICORB_RX_BINARY_REGEXP_UTF8_STRING
    ? "incompatible encoding regexp match (BINARY (ASCII-8BIT) regexp with UTF-8 string)"
    : "incompatible encoding regexp match (UTF-8 regexp with BINARY (ASCII-8BIT) string)";
}

/* a byte past 0x7F in s */
static bool
picorb_rx_has_high(const uint8_t *s, size_t len)
{
  for (size_t i = 0; i < len; i++) {
    if (s[i] >= 0x80) return true;
  }
  return false;
}

/* The letters of the options that are on, in CRuby's order "mixn":
 * NOENCODING is the n Regexp#inspect appends, FIXEDENCODING has no
 * letter. out holds at least 5 bytes; returns the length. */
static int
picorb_rx_letters(int options, char *out)
{
  int n = 0;
  if (options & PICORB_RX_MULTILINE) out[n++] = 'm';
  if (options & PICORB_RX_IGNORECASE) out[n++] = 'i';
  if (options & PICORB_RX_EXTENDED) out[n++] = 'x';
  if (options & PICORB_RX_NOENCODING) out[n++] = 'n';
  out[n] = '\0';
  return n;
}

/* The prefix of Regexp#to_s: "(?mix:" with the options that are off
 * behind a '-', as CRuby spells it: "(?i-mx:". The encoding options
 * have no place in it. out holds at least 8 bytes; returns the length. */
static int
picorb_rx_to_s_prefix(int options, char *out)
{
  int n = 0;
  out[n++] = '(';
  out[n++] = '?';
  n += picorb_rx_letters(options & PICORB_RX_SYNTAX, out + n);
  int off = (~options) & (PICORB_RX_MULTILINE | PICORB_RX_IGNORECASE | PICORB_RX_EXTENDED);
  if (off) {
    out[n++] = '-';
    n += picorb_rx_letters(off, out + n);
  }
  out[n++] = ':';
  out[n] = '\0';
  return n;
}

/* A UTF-8 continuation byte is 10xxxxxx. */
static bool
picorb_utf8_cont(uint8_t b)
{
  return (b & 0xC0) == 0x80;
}

/* Character offset -> byte offset. cpos == number of characters gives
 * len. Returns -1 when cpos is past the end. */
static long
picorb_utf8_char_to_byte(const uint8_t *s, size_t len, long cpos)
{
  if (cpos < 0) return -1;
  size_t b = 0;
  long c = 0;
  while (c < cpos && b < len) {
    b++;
    while (b < len && picorb_utf8_cont(s[b])) b++;
    c++;
  }
  if (c < cpos) return -1;
  return (long)b;
}

/* Byte offset -> character offset: the characters that start before
 * boff. boff is at a character boundary when it came from the engine. */
static long
picorb_utf8_byte_to_char(const uint8_t *s, size_t len, long boff)
{
  if (boff < 0) return -1;
  if ((size_t)boff > len) boff = (long)len;
  long c = 0;
  for (long b = 0; b < boff; b++) {
    if (!picorb_utf8_cont(s[b])) c++;
  }
  return c;
}

/* Number of characters in s */
static long
picorb_utf8_length(const uint8_t *s, size_t len)
{
  return picorb_utf8_byte_to_char(s, len, (long)len);
}

/* Bytes of the character that starts at s[i]: at least 1, never past len */
static size_t
picorb_utf8_charlen(const uint8_t *s, size_t len, size_t i)
{
  size_t n = 1;
  while (i + n < len && picorb_utf8_cont(s[i + n])) n++;
  return n;
}

/* ---- the loops behind sub, gsub, scan and split ----
 * The VM bindings cannot share String or Array construction, so the
 * loops below take a callback: emit appends bytes to the result the
 * binding is building, on_match hands over one match, on_piece one
 * byte range. What the loops share is the part that is easy to get
 * wrong: where the next search starts after an empty match, and how
 * pieces and limits fall out of split. */

typedef void (*picorb_rx_emit)(void *ctx, const uint8_t *p, size_t n);
typedef void (*picorb_rx_on_match)(void *ctx, const int32_t *caps, int nsave);
typedef void (*picorb_rx_on_piece)(void *ctx, size_t b, size_t e);

/* a pattern has at most REGEX_MAX_GROUPS groups, two positions each */
#define PICORB_RX_MAX_NSAVE (2 * REGEX_MAX_GROUPS)

/* Regexp.escape: a backslash before every byte the engine reads as
 * syntax, and \n \t \r \f \v spelled out. A space stays a space. */
static void
picorb_rx_escape(const uint8_t *s, size_t len, picorb_rx_emit emit, void *ctx)
{
  static const char syntax[] = ".*+?()[]{}|^$\\/#-";
  for (size_t i = 0; i < len; i++) {
    uint8_t c = s[i];
    const char *spelled = NULL;
    switch (c) {
    case '\n': spelled = "\\n"; break;
    case '\t': spelled = "\\t"; break;
    case '\r': spelled = "\\r"; break;
    case '\f': spelled = "\\f"; break;
    case '\v': spelled = "\\v"; break;
    default: break;
    }
    if (spelled) {
      emit(ctx, (const uint8_t *)spelled, 2);
    } else if (c && strchr(syntax, (char)c)) {
      emit(ctx, (const uint8_t *)"\\", 1);
      emit(ctx, s + i, 1);
    } else {
      emit(ctx, s + i, 1);
    }
  }
}

/* The group a name stands for: among the groups with that name, the
 * last one that took part in the match, or the last one when none
 * did (caps may be NULL to skip that). -1 when no group has the name. */
static int
picorb_rx_group_named(const uint32_t *prog, const int32_t *caps,
                      const uint8_t *name, size_t nlen)
{
  int n = (int)prog[1] / 2;
  int found = -1;
  for (int g = 1; g < n; g++) {
    size_t len;
    const uint8_t *gname = regex_group_name(prog, g, &len);
    if (!gname || len != nlen || memcmp(gname, name, nlen) != 0) continue;
    if (found < 0 || !caps || caps[2 * g] >= 0 || caps[2 * found] < 0) found = g;
  }
  return found;
}

/* true when group g carries a name that no lower group has, so a
 * walk over the groups lists each name once */
static bool
picorb_rx_name_is_first(const uint32_t *prog, int g)
{
  size_t len;
  const uint8_t *name = regex_group_name(prog, g, &len);
  if (!name) return false;
  for (int h = 1; h < g; h++) {
    size_t hlen;
    const uint8_t *hname = regex_group_name(prog, h, &hlen);
    if (hname && hlen == len && memcmp(hname, name, len) == 0) return false;
  }
  return true;
}

/* Expand a replacement template against one match: \0 and \& are
 * the whole match, \1..\9 a group (nothing when it did not take part
 * or does not exist), \k<name> a named group, \\ a backslash. Any
 * other \x stays as written. Returns false on a \k<name> the pattern
 * does not have, with *bad_name and *bad_len pointing at the name. */
static bool
picorb_rx_expand(const uint32_t *prog, const uint8_t *repl, size_t rlen, const uint8_t *s,
                 const int32_t *caps, int nsave, picorb_rx_emit emit, void *ctx,
                 const uint8_t **bad_name, size_t *bad_len)
{
  size_t run = 0;
  for (size_t i = 0; i < rlen; i++) {
    if (repl[i] != '\\' || i + 1 >= rlen) continue;
    uint8_t c = repl[i + 1];
    int group = -1;
    size_t skip = 1;
    if (c == '0' || c == '&') group = 0;
    else if ('1' <= c && c <= '9') group = c - '0';
    else if (c == 'k' && i + 2 < rlen && repl[i + 2] == '<') {
      size_t close = i + 3;
      while (close < rlen && repl[close] != '>') close++;
      if (close >= rlen) continue;
      group = picorb_rx_group_named(prog, caps, repl + i + 3, close - (i + 3));
      if (group < 0) {
        *bad_name = repl + i + 3;
        *bad_len = close - (i + 3);
        return false;
      }
      skip = close - i;
    }
    else if (c != '\\') continue;
    emit(ctx, repl + run, i - run);
    if (group < 0) {
      emit(ctx, (const uint8_t *)"\\", 1);
    } else if (2 * group + 1 < nsave && caps[2 * group] >= 0) {
      emit(ctx, s + caps[2 * group], (size_t)(caps[2 * group + 1] - caps[2 * group]));
    }
    i += skip;
    run = i + 1;
  }
  emit(ctx, repl + run, rlen - run);
  return true;
}

/* sub (global false) or gsub (global true) with a template. Emits
 * the whole result and returns the number of matches; with 0 the
 * caller keeps the subject as it was, and with -1 the template named
 * a group the pattern does not have (*bad_name, *bad_len), which the
 * caller reports as IndexError. After an empty match one unit (a
 * character, or a byte when the match runs by byte) is copied and the
 * search resumes behind it. bytes is the mode picorb_rx_mode gave the
 * subject; the four loops here take it the same way. */
static int
picorb_rx_sub(const uint32_t *prog, uint32_t *scratch, const uint8_t *s, size_t len,
              const uint8_t *repl, size_t rlen, bool global, bool bytes, int32_t *last_caps,
              picorb_rx_emit emit, void *ctx, const uint8_t **bad_name, size_t *bad_len)
{
  int32_t caps[PICORB_RX_MAX_NSAVE];
  int nsave = (int)prog[1];
  size_t pos = 0, last = 0;
  int count = 0;
  while (pos <= len) {
    if (!regex_exec(prog, s, len, pos, caps, false, bytes, scratch)) break;
    size_t b = (size_t)caps[0], e = (size_t)caps[1];
    count++;
    if (last_caps) memcpy(last_caps, caps, sizeof(int32_t) * (size_t)nsave);
    emit(ctx, s + last, b - last);
    if (!picorb_rx_expand(prog, repl, rlen, s, caps, nsave, emit, ctx, bad_name, bad_len)) return -1;
    if (e == b) {
      if (b >= len) { last = len; break; }
      size_t w = bytes ? 1 : picorb_utf8_charlen(s, len, b);
      emit(ctx, s + b, w);
      pos = last = b + w;
    } else {
      pos = last = e;
    }
    if (!global) break;
  }
  if (count) emit(ctx, s + last, len - last);
  return count;
}

/* scan: every match in order, the same stepping as gsub */
static int
picorb_rx_scan(const uint32_t *prog, uint32_t *scratch, const uint8_t *s, size_t len,
               bool bytes, int32_t *last_caps, picorb_rx_on_match on_match, void *ctx)
{
  int32_t caps[PICORB_RX_MAX_NSAVE];
  int nsave = (int)prog[1];
  size_t pos = 0;
  int count = 0;
  while (pos <= len) {
    if (!regex_exec(prog, s, len, pos, caps, false, bytes, scratch)) break;
    size_t b = (size_t)caps[0], e = (size_t)caps[1];
    count++;
    if (last_caps) memcpy(last_caps, caps, sizeof(int32_t) * (size_t)nsave);
    on_match(ctx, caps, nsave);
    if (e == b) {
      if (b >= len) break;
      pos = b + (bytes ? 1 : picorb_utf8_charlen(s, len, b));
    } else {
      pos = e;
    }
  }
  return count;
}

/* rindex: the last match that starts at byte offset max_start or
 * before it. Matches are enumerated forward, each search resuming
 * one character behind the start of the last one found, so every
 * start that has a match is seen once. Fills caps and returns true
 * when there is one. */
static bool
picorb_rx_rindex(const uint32_t *prog, uint32_t *scratch, const uint8_t *s, size_t len,
                 size_t max_start, bool bytes, int32_t *caps)
{
  int32_t found[PICORB_RX_MAX_NSAVE];
  int nsave = (int)prog[1];
  bool hit = false;
  size_t pos = 0;
  if (regex_prog_flags(prog) & (int)REGEX_HAS_KEEP) {
    /* a match does not tell where the pattern began: try each place */
    pos = max_start < len ? max_start : len;
    for (;;) {
      if (regex_exec_at(prog, s, len, pos, caps, false, bytes, true, scratch)) return true;
      if (scratch[0] || pos == 0) return false;
      pos--;
      while (!bytes && 0 < pos && picorb_utf8_cont(s[pos])) pos--;
    }
  }
  while (pos <= len && pos <= max_start) {
    if (!regex_exec(prog, s, len, pos, found, false, bytes, scratch)) break;
    size_t b = (size_t)found[0];
    if (b > max_start) break;
    memcpy(caps, found, sizeof(int32_t) * (size_t)nsave);
    hit = true;
    if (b >= len) break;
    pos = b + (bytes ? 1 : picorb_utf8_charlen(s, len, b));
  }
  return hit;
}

/* split: the pieces between matches, then the groups of each match
 * that took part, as CRuby does. An empty subject gives no piece. An
 * empty match where the search began splits one character further on.
 * With limit > 0 at most limit pieces come out, the last one holding the
 * rest; the caller drops trailing empty pieces when limit is 0. */
static void
picorb_rx_split(const uint32_t *prog, uint32_t *scratch, const uint8_t *s, size_t len,
                long limit, bool bytes, picorb_rx_on_piece on_piece, void *ctx)
{
  int32_t caps[PICORB_RX_MAX_NSAVE];
  int nsave = (int)prog[1];
  size_t pos = 0, beg = 0;
  bool stepped = false; /* pos is a character past beg, for an empty match there */
  long count = 0;
  /* regex_exec_error reads scratch[0]: a split that runs no search
     leaves no error from an earlier one */
  scratch[0] = 0;
  if (len == 0) return;
  while (pos <= len) {
    if (limit > 0 && count >= limit - 1) break;
    if (!regex_exec(prog, s, len, pos, caps, false, bytes, scratch)) break;
    size_t b = (size_t)caps[0], e = (size_t)caps[1];
    bool empty = b == e && b == pos;
    if (!empty || stepped) {
      on_piece(ctx, beg, b);
      count++;
      for (int g = 1; 2 * g + 1 < nsave; g++) {
        if (caps[2 * g] >= 0) on_piece(ctx, (size_t)caps[2 * g], (size_t)caps[2 * g + 1]);
      }
      pos = beg = e;
    }
    stepped = empty;
    if (empty) pos += bytes || len <= pos ? 1 : picorb_utf8_charlen(s, len, pos);
  }
  on_piece(ctx, beg, len);
}

#if defined(PICORB_VM_MRUBY)
#include "mruby/regexp.c"
#elif defined(PICORB_VM_MRUBYC)
#include "mrubyc/regexp.c"
#endif
