#include "mruby.h"
#include "mruby/presym.h"
#include "mruby/class.h"
#include "mruby/data.h"
#include "mruby/string.h"
#include "mruby/variable.h"
#include "mruby/array.h"
#include "mruby/hash.h"
#include "mruby/proc.h"
#include "mruby/internal.h"
#include "mruby/khash.h"

#include <string.h>
#include <stdio.h>

/*
 * Regexp: a data object holding the compiled program and a scratch
 * block for the VM, sized once at compile time, so a match on the Pike
 * VM allocates nothing (the backtracker of a pattern with a
 * backreference does). The pattern text is the ivar @source, which
 * the GC marks.
 *
 * MatchData: a data object holding the capture positions as byte
 * offsets, with the subject as @string (itself when it is frozen, a
 * frozen copy otherwise, as CRuby's rb_str_new_frozen) and the Regexp
 * as @regexp. The rest-argument specs are the no-copy "*!": nothing here
 * keeps argv past the call.
 */

typedef struct {
  uint32_t *prog;      /* engine words, mrb_malloc'd */
  uint32_t *scratch;   /* regex_scratch_words(prog) words */
  int options;         /* Ruby option bits */
  size_t footprint;    /* bytes of prog and scratch */
} picorb_regexp;

typedef struct {
  int32_t *caps;       /* nsave byte offsets, -1 for a group not taken */
  int nsave;
  mrb_bool bytes;      /* the match ran by byte: offsets are reported as bytes */
  mrb_bool busy;       /* Ruby code has seen this object: never refilled */
} picorb_match_data;

static struct RClass *class_Regexp;
static struct RClass *class_MatchData;

/* The engine allocates through these names: the compiler, and the
 * backtracker that runs a pattern with a backreference. Each call into
 * the engine runs under the mrb_state of the method that makes it,
 * which sets rx_mrb first: regexp_new before a compile, get_regexp
 * before a search. */
static mrb_state *rx_mrb;

void *
regex_malloc(size_t n)
{
  return mrb_malloc_simple(rx_mrb, n);
}

void *
regex_realloc(void *p, size_t n)
{
  return mrb_realloc_simple(rx_mrb, p, n);
}

void
regex_free(void *p)
{
  mrb_free(rx_mrb, p);
}

static void
regexp_free(mrb_state *mrb, void *ptr)
{
  picorb_regexp *re = (picorb_regexp *)ptr;
  if (re) {
    mrb_free(mrb, re->prog);
    mrb_free(mrb, re->scratch);
    mrb_free(mrb, re);
  }
}

static void
match_data_free(mrb_state *mrb, void *ptr)
{
  picorb_match_data *md = (picorb_match_data *)ptr;
  if (md) {
    mrb_free(mrb, md->caps);
    mrb_free(mrb, md);
  }
}

static const struct mrb_data_type regexp_type = { "picorb_regexp", regexp_free };
static const struct mrb_data_type match_data_type = { "picorb_match_data", match_data_free };

/* ---- one Regexp per literal ----
 * The compiler evaluates a regexp literal as Regexp.compile(source), so
 * without a cache every evaluation compiled the pattern again and made a
 * Regexp and its frozen source. Regexp.compile (that entry only: Regexp.new
 * stays fresh and unfrozen, as in CRuby) answers one frozen Regexp per
 * pattern bytes, options and byte flag from a FIFO of
 * PICORB_REGEXP_CACHE_SIZE slots, held in an Array registered with the GC
 * and indexed by a khash whose keys point into each entry's frozen
 * @source. A literal is frozen in CRuby too. 0 turns the cache off.
 * An entry keeps its compiled program and scratch block alive: about
 * 300 bytes for /a/, 1.1 KB for /GET (\S+)/, 5.6 KB for a 47-byte date
 * pattern, 47 KB for an alternation of 100 words. A Regexp larger than
 * PICORB_REGEXP_CACHE_MAX_BYTES is answered frozen but not entered, so
 * the cache holds at most PICORB_REGEXP_CACHE_SIZE times that. */
#ifndef PICORB_REGEXP_CACHE_SIZE
#ifdef PICORB_PLATFORM_POSIX
#define PICORB_REGEXP_CACHE_SIZE 32
#else
#define PICORB_REGEXP_CACHE_SIZE 8
#endif
#endif
#ifndef PICORB_REGEXP_CACHE_MAX_BYTES
#ifdef PICORB_PLATFORM_POSIX
#define PICORB_REGEXP_CACHE_MAX_BYTES 16384
#else
#define PICORB_REGEXP_CACHE_MAX_BYTES 1024
#endif
#endif

#if PICORB_REGEXP_CACHE_SIZE > 0

typedef struct {
  const char *p;
  mrb_int len;
  int options;
  mrb_bool bytes;
} rx_key;

static khint_t
rx_key_hash(mrb_state *mrb, rx_key k)
{
  khint_t h = (khint_t)k.options * 31u + (khint_t)k.bytes;
  for (mrb_int i = 0; i < k.len; i++) h = h * 33u + (uint8_t)k.p[i];
  return h;
}

static khint_t
rx_key_eq(mrb_state *mrb, rx_key a, rx_key b)
{
  return a.len == b.len && a.options == b.options && a.bytes == b.bytes &&
         memcmp(a.p, b.p, (size_t)a.len) == 0;
}

KHASH_DECLARE(rx_cache, rx_key, int, TRUE)
KHASH_DEFINE(rx_cache, rx_key, int, TRUE, rx_key_hash, rx_key_eq)

static khash_t(rx_cache) *rx_index;              /* key -> slot */
static rx_key rx_keys[PICORB_REGEXP_CACHE_SIZE];  /* the key each slot was entered under */
static mrb_value rx_slots;                        /* Array: the Regexp of each slot, or nil */
static int rx_next;                               /* the slot the next entry takes */
#endif

static void
raise_nomem(mrb_state *mrb)
{
  mrb_exc_raise(mrb, mrb_obj_value(mrb->nomem_err));
}

static picorb_regexp *
get_regexp(mrb_state *mrb, mrb_value obj)
{
  rx_mrb = mrb;   /* the search that follows may allocate */
  return (picorb_regexp *)mrb_data_get_ptr(mrb, obj, &regexp_type);
}

static picorb_match_data *
get_match_data(mrb_state *mrb, mrb_value obj)
{
  return (picorb_match_data *)mrb_data_get_ptr(mrb, obj, &match_data_type);
}

static mrb_bool
regexp_p(mrb_state *mrb, mrb_value obj)
{
  return mrb_obj_is_kind_of(mrb, obj, class_Regexp);
}

/* ---- Regexp ---- */

/* The compiled pattern. bytes compiles the pattern by byte besides what
 * options say: a binary (String#b) pattern String is read that way, as
 * in CRuby */
static picorb_regexp *
regexp_compile(mrb_state *mrb, const char *src, mrb_int slen, int options, mrb_bool bytes)
{
  size_t nwords;
  const char *err;
  size_t err_at;

  rx_mrb = mrb;
  int flags = picorb_rx_engine_flags(options);
  if (bytes) flags |= (int)REGEX_BYTES;
  uint32_t *prog = regex_compile_words((const uint8_t *)src, (size_t)slen, flags,
                                          &nwords, &err, &err_at);
  if (!prog) {
    mrb_raisef(mrb, E_REGEXP_ERROR, "%s at byte %i: /%l/",
               err, (mrb_int)err_at, src, (size_t)slen);
  }
  uint32_t *scratch = (uint32_t *)mrb_malloc_simple(mrb, sizeof(uint32_t) * regex_scratch_words(prog));
  picorb_regexp *re = (picorb_regexp *)mrb_malloc_simple(mrb, sizeof(picorb_regexp));
  if (!scratch || !re) {
    mrb_free(mrb, prog);
    mrb_free(mrb, scratch);
    mrb_free(mrb, re);
    raise_nomem(mrb);
  }
  scratch[0] = 0;   /* no search yet, no error (regex_exec_error) */
  re->prog = prog;
  re->scratch = scratch;
  re->options = options;
  re->footprint = sizeof(uint32_t) * (nwords + regex_scratch_words(prog));
  return re;
}

static mrb_value
regexp_new(mrb_state *mrb, const char *src, mrb_int slen, int options, mrb_bool bytes)
{
  picorb_regexp *re = regexp_compile(mrb, src, slen, options, bytes);
  struct RData *data = mrb_data_object_alloc(mrb, class_Regexp, re, &regexp_type);
  mrb_value obj = mrb_obj_value(data);
  mrb_value source = mrb_str_new(mrb, src, slen);
  mrb_obj_freeze(mrb, source);
  mrb_iv_set(mrb, obj, MRB_IVSYM(source), source);
  return obj;
}

/* The cached frozen Regexp for a pattern, compiled on the first request;
 * the oldest entry makes room when the slots are full. One larger than
 * PICORB_REGEXP_CACHE_MAX_BYTES is frozen and not entered. */
static mrb_value
regexp_cached(mrb_state *mrb, const char *src, mrb_int slen, int options, mrb_bool bytes)
{
#if PICORB_REGEXP_CACHE_SIZE > 0
  rx_key key = { src, slen, options, bytes };
  khiter_t k = kh_get(rx_cache, mrb, rx_index, key);
  if (k != kh_end(rx_index)) return RARRAY_PTR(rx_slots)[kh_value(rx_cache, rx_index, k)];

  mrb_value re = regexp_new(mrb, src, slen, options, bytes);
  mrb_obj_freeze(mrb, re);
  if (PICORB_REGEXP_CACHE_MAX_BYTES < get_regexp(mrb, re)->footprint) return re;
  int slot = rx_next;
  if (!mrb_nil_p(RARRAY_PTR(rx_slots)[slot])) {
    k = kh_get(rx_cache, mrb, rx_index, rx_keys[slot]);
    if (k != kh_end(rx_index)) kh_del(rx_cache, mrb, rx_index, k);
  }
  mrb_ary_set(mrb, rx_slots, slot, re);
  mrb_value source = mrb_iv_get(mrb, re, MRB_IVSYM(source));
  rx_key entered = { RSTRING_PTR(source), RSTRING_LEN(source), options, bytes };
  rx_keys[slot] = entered;
  k = kh_put(rx_cache, mrb, rx_index, entered);
  kh_value(rx_cache, rx_index, k) = slot;
  rx_next = (slot + 1) % PICORB_REGEXP_CACHE_SIZE;
  return re;
#else
  return regexp_new(mrb, src, slen, options, bytes);
#endif
}

/* the options an argument of Regexp.compile stands for */
static int
options_from_arg(mrb_state *mrb, mrb_value flags)
{
  if (mrb_nil_p(flags) || mrb_false_p(flags)) return 0;
  if (mrb_string_p(flags)) {
    int options = picorb_rx_options_from_letters(RSTRING_PTR(flags), (size_t)RSTRING_LEN(flags));
    if (options < 0) {
      mrb_raisef(mrb, E_ARGUMENT_ERROR, "unknown regexp option: %v", flags);
    }
    return options;
  }
  if (mrb_integer_p(flags)) {
    return (int)(mrb_integer(flags) & PICORB_RX_ALL);
  }
  /* any other truthy value means IGNORECASE, as in CRuby */
  return PICORB_RX_IGNORECASE;
}

/* the Regexp for the arguments (pattern, options = nil, encoding = nil);
 * with cached, a String pattern is served from the literal cache */
static mrb_value
regexp_from_args(mrb_state *mrb, mrb_bool cached)
{
  mrb_value pattern;
  mrb_value flags = mrb_nil_value();
  mrb_value enc = mrb_nil_value();
  mrb_get_args(mrb, "o|oo", &pattern, &flags, &enc);
  /* enc is accepted and ignored: text is UTF-8 */

  if (regexp_p(mrb, pattern)) {
    picorb_regexp *re = get_regexp(mrb, pattern);
    mrb_value source = mrb_iv_get(mrb, pattern, MRB_IVSYM(source));
    return regexp_new(mrb, RSTRING_PTR(source), RSTRING_LEN(source), re->options,
                      (regex_prog_flags(re->prog) & (int)REGEX_BYTES) != 0);
  }
  mrb_ensure_string_type(mrb, pattern);
  int options = options_from_arg(mrb, flags);
  /* a binary pattern String makes a byte regexp with a fixed encoding, as in CRuby */
  mrb_bool binary = RSTR_BINARY_P(mrb_str_ptr(pattern));
  if (binary) options |= PICORB_RX_FIXEDENCODING;
  if (cached) {
    return regexp_cached(mrb, RSTRING_PTR(pattern), RSTRING_LEN(pattern), options, binary);
  }
  return regexp_new(mrb, RSTRING_PTR(pattern), RSTRING_LEN(pattern), options, binary);
}

/* Regexp.compile, what a literal evaluates to */
static mrb_value
mrb_regexp_s_compile(mrb_state *mrb, mrb_value klass)
{
  return regexp_from_args(mrb, TRUE);
}

/* Regexp.new: a fresh unfrozen Regexp */
static mrb_value
mrb_regexp_s_new(mrb_state *mrb, mrb_value klass)
{
  return regexp_from_args(mrb, FALSE);
}

/* Regexp.__cache_size -> the slots of the literal cache, for the tests */
static mrb_value
mrb_regexp_s_cache_size(mrb_state *mrb, mrb_value klass)
{
  return mrb_int_value(mrb, PICORB_REGEXP_CACHE_SIZE);
}

/* Regexp#__footprint -> bytes of its program and scratch, for the tests */
static mrb_value
mrb_regexp_footprint(mrb_state *mrb, mrb_value self)
{
  return mrb_int_value(mrb, (mrb_int)get_regexp(mrb, self)->footprint);
}

/* Regexp.__cache_max_bytes -> the largest Regexp the cache takes */
static mrb_value
mrb_regexp_s_cache_max_bytes(mrb_state *mrb, mrb_value klass)
{
  return mrb_int_value(mrb, PICORB_REGEXP_CACHE_MAX_BYTES);
}

/* Regexp#initialize_copy(other), for dup and clone: mruby makes the copy
 * with no data and copies @source; the copy compiles the source again,
 * as Regexp.new(regexp) does, for a program and a scratch of its own.
 * A frozen receiver, which a literal's shared Regexp is, is refused. */
static mrb_value
mrb_regexp_init_copy(mrb_state *mrb, mrb_value copy)
{
  mrb_value src;
  mrb_get_args(mrb, "o", &src);
  if (mrb_obj_equal(mrb, copy, src)) return copy;
  mrb_check_frozen_value(mrb, copy);
  if (!mrb_obj_is_instance_of(mrb, src, mrb_obj_class(mrb, copy))) {
    mrb_raise(mrb, E_TYPE_ERROR, "initialize_copy should take same class object");
  }
  picorb_regexp *from = get_regexp(mrb, src);
  if (from == NULL) {
    mrb_raise(mrb, E_TYPE_ERROR, "uninitialized Regexp");
  }
  mrb_value source = mrb_iv_get(mrb, src, MRB_IVSYM(source));
  picorb_regexp *re = regexp_compile(mrb, RSTRING_PTR(source), RSTRING_LEN(source), from->options,
                                     (regex_prog_flags(from->prog) & (int)REGEX_BYTES) != 0);
  regexp_free(mrb, DATA_PTR(copy));
  mrb_data_init(copy, re, &regexp_type);
  return copy;
}

/* A search that could not give the right answer is an error, not a
 * miss (regex_exec_error) */
static void
regexp_check_exec(mrb_state *mrb, picorb_regexp *re)
{
  const char *e = regex_exec_error(re->prog, re->scratch);
  if (e) mrb_raise(mrb, E_REGEXP_ERROR, e);
}

/* a byte past 0x7F in str: the coderange answers when it is known */
static mrb_bool
str_has_high(mrb_value str)
{
  struct RString *s = mrb_str_ptr(str);
  if (RSTR_CODERANGE(s) == MRB_STR_CODERANGE_7BIT) return FALSE;
  return picorb_rx_has_high((const uint8_t *)RSTR_PTR(s), (size_t)RSTR_LEN(s));
}

/* Encoding::CompatibilityError where the build has Encoding, defined
 * under it here when the build has not (Encoding comes from a gem
 * initialized after this one, so it cannot be defined at init);
 * ArgumentError in a build without Encoding */
static void
raise_incompatible(mrb_state *mrb, int mode)
{
  struct RClass *c = E_ARGUMENT_ERROR;
  mrb_value object = mrb_obj_value(mrb->object_class);
  mrb_sym enc_sym = mrb_intern_lit(mrb, "Encoding");
  if (mrb_const_defined_at(mrb, object, enc_sym)) {
    mrb_value enc = mrb_const_get(mrb, object, enc_sym);
    mrb_sym err_sym = mrb_intern_lit(mrb, "CompatibilityError");
    if (mrb_class_p(enc) || mrb_module_p(enc)) {
      if (mrb_const_defined_at(mrb, enc, err_sym)) {
        mrb_value k = mrb_const_get(mrb, enc, err_sym);
        if (mrb_class_p(k)) c = mrb_class_ptr(k);
      }
      else {
        struct RClass *super = E_STANDARD_ERROR;
        mrb_sym base_sym = mrb_intern_lit(mrb, "EncodingError");
        if (mrb_const_defined_at(mrb, object, base_sym)) {
          mrb_value base = mrb_const_get(mrb, object, base_sym);
          if (mrb_class_p(base)) super = mrb_class_ptr(base);
        }
        c = mrb_define_class_under_id(mrb, mrb_class_ptr(enc), err_sym, super);
      }
    }
  }
  mrb_raise(mrb, c, picorb_rx_mode_error(mode));
}

/* TRUE when a match of re over str runs by byte, FALSE when by
 * character; raises for the pairings picorb_rx_mode refuses */
static mrb_bool
regexp_bytes_p(mrb_state *mrb, picorb_regexp *re, mrb_value str)
{
  int flags = regex_prog_flags(re->prog);
  mrb_bool binary = RSTR_BINARY_P(mrb_str_ptr(str));
  /* the subject's bytes matter only where the two readings differ: a
   * pattern with a unit past 0x7F, compiled one way, over a subject of
   * the other kind. The default path, UTF-8 over UTF-8, never scans. */
  mrb_bool high = FALSE;
  if ((flags & (int)REGEX_HAS_HIGH) && (((flags & (int)REGEX_BYTES) != 0) != binary)) high = str_has_high(str);
  int mode = picorb_rx_mode(flags, binary, high);
  if (mode < 0) raise_incompatible(mrb, mode);
  return mode == PICORB_RX_BYTES;
}

/* Run re over str from position cpos, a character offset when the match
 * runs by character and a byte offset when by byte (*bytes, when given,
 * says which). caps gets the byte offsets. False when cpos is outside
 * the string or nothing matches. */

static mrb_bool
regexp_run(mrb_state *mrb, picorb_regexp *re, mrb_value str, mrb_int cpos, int32_t *caps, mrb_bool first_only, mrb_bool *bytes)
{
  const uint8_t *s = (const uint8_t *)RSTRING_PTR(str);
  size_t len = (size_t)RSTRING_LEN(str);
  mrb_bool by = regexp_bytes_p(mrb, re, str);
  if (bytes) *bytes = by;
  long b;
  if (by) {
    if (cpos < 0) cpos += (mrb_int)len;
    if (cpos < 0 || (size_t)cpos > len) return FALSE;
    b = (long)cpos;
  }
  else {
    if (cpos < 0) {
      cpos += picorb_utf8_length(s, len);
      if (cpos < 0) return FALSE;
    }
    b = picorb_utf8_char_to_byte(s, len, (long)cpos);
    if (b < 0) return FALSE;
  }
  mrb_bool hit = regex_exec(re->prog, s, len, (size_t)b, caps, first_only, by, re->scratch);
  if (!hit) regexp_check_exec(mrb, re);
  return hit;
}

static mrb_value last_match(mrb_state *mrb);

/* The subject a MatchData keeps: str itself when it is frozen, the frozen
 * copy `kept` of an earlier match when it is the same text (bytes and
 * encoding), else a frozen copy, as CRuby's rb_str_new_frozen makes one. */
static mrb_value
frozen_subject(mrb_state *mrb, mrb_value str, mrb_value kept)
{
  if (mrb_frozen_p(mrb_obj_ptr(str))) return str;
  if (mrb_string_p(kept) && RSTRING_LEN(kept) == RSTRING_LEN(str) &&
      RSTR_BINARY_P(mrb_str_ptr(kept)) == RSTR_BINARY_P(mrb_str_ptr(str)) &&
      memcmp(RSTRING_PTR(kept), RSTRING_PTR(str), (size_t)RSTRING_LEN(str)) == 0) {
    return kept;
  }
  mrb_value frozen = mrb_str_dup(mrb, str);
  mrb_obj_freeze(mrb, frozen);
  return frozen;
}

/* The MatchData for a match of re_obj over str. With reuse, the calling
 * scope's $~ is refilled in place while nothing has seen it (its only
 * reference is the scope's slot, so the refill cannot be observed), as
 * CRuby does short of its MATCH_BUSY flag; a MatchData that reached Ruby
 * code (busy) is left intact and a new object is made. reuse is for a match that is published
 * as $~ and nowhere else: a caller that hands the MatchData to Ruby code
 * passes FALSE, or __smatch, which leaves $~ alone, would change it. */
static mrb_value
match_data_new(mrb_state *mrb, mrb_value re_obj, mrb_value str, const int32_t *caps, int nsave, mrb_bool bytes, mrb_bool reuse)
{
  mrb_value cur = reuse ? last_match(mrb) : mrb_nil_value();
  if (mrb_data_p(cur) && DATA_TYPE(cur) == &match_data_type) {
    picorb_match_data *old = (picorb_match_data *)DATA_PTR(cur);
    if (old && !old->busy) {
      mrb_value frozen = frozen_subject(mrb, str, mrb_iv_get(mrb, cur, MRB_IVSYM(string)));
      if (old->nsave != nsave) {
        int32_t *grown = (int32_t *)mrb_realloc_simple(mrb, old->caps, sizeof(int32_t) * (size_t)nsave);
        if (!grown) raise_nomem(mrb);
        old->caps = grown;
        old->nsave = nsave;
      }
      memcpy(old->caps, caps, sizeof(int32_t) * (size_t)nsave);
      old->bytes = bytes;
      mrb_iv_set(mrb, cur, MRB_IVSYM(string), frozen);
      mrb_iv_set(mrb, cur, MRB_IVSYM(regexp), re_obj);
      return cur;
    }
  }
  int32_t *copy = (int32_t *)mrb_malloc_simple(mrb, sizeof(int32_t) * (size_t)nsave);
  picorb_match_data *md = (picorb_match_data *)mrb_malloc_simple(mrb, sizeof(picorb_match_data));
  if (!copy || !md) {
    mrb_free(mrb, copy);
    mrb_free(mrb, md);
    raise_nomem(mrb);
  }
  memcpy(copy, caps, sizeof(int32_t) * (size_t)nsave);
  md->caps = copy;
  md->nsave = nsave;
  md->bytes = bytes;
  md->busy = FALSE;

  struct RData *data = mrb_data_object_alloc(mrb, class_MatchData, md, &match_data_type);
  mrb_value obj = mrb_obj_value(data);
  mrb_iv_set(mrb, obj, MRB_IVSYM(string), frozen_subject(mrb, str, mrb_nil_value()));
  mrb_iv_set(mrb, obj, MRB_IVSYM(regexp), re_obj);
  return obj;
}

/* md has reached Ruby code: it is never refilled from now on */
static void
match_data_expose(mrb_state *mrb, mrb_value md)
{
  if (mrb_data_p(md) && DATA_TYPE(md) == &match_data_type && DATA_PTR(md)) {
    ((picorb_match_data *)DATA_PTR(md))->busy = TRUE;
  }
}

/* MatchData#initialize_copy(other), for dup and clone: mruby makes the
 * copy with no data and copies @string and @regexp; the copy gets the
 * capture positions of its own, and is seen by the code that made it */
static mrb_value
mrb_match_data_init_copy(mrb_state *mrb, mrb_value copy)
{
  mrb_value src;
  mrb_get_args(mrb, "o", &src);
  if (mrb_obj_equal(mrb, copy, src)) return copy;
  if (!mrb_obj_is_instance_of(mrb, src, mrb_obj_class(mrb, copy))) {
    mrb_raise(mrb, E_TYPE_ERROR, "initialize_copy should take same class object");
  }
  picorb_match_data *from = get_match_data(mrb, src);
  if (from == NULL) {
    mrb_raise(mrb, E_TYPE_ERROR, "uninitialized MatchData");
  }
  int32_t *caps = (int32_t *)mrb_malloc_simple(mrb, sizeof(int32_t) * (size_t)from->nsave);
  picorb_match_data *md = (picorb_match_data *)mrb_malloc_simple(mrb, sizeof(picorb_match_data));
  if (!caps || !md) {
    mrb_free(mrb, caps);
    mrb_free(mrb, md);
    raise_nomem(mrb);
  }
  memcpy(caps, from->caps, sizeof(int32_t) * (size_t)from->nsave);
  md->caps = caps;
  md->nsave = from->nsave;
  md->bytes = from->bytes;
  md->busy = TRUE;
  match_data_free(mrb, DATA_PTR(copy));
  mrb_data_init(copy, md, &match_data_type);
  return copy;
}

/* $~ belongs to the method scope, as in CRuby. mruby keeps one slot of
 * special variables per Ruby scope (MRB_SVAR_BACKREF); a C method writing
 * it reaches the Ruby frame that called it, and a block reaches the scope
 * it was written in. The name $~ dispatches to the same slot through the
 * virtual global registered at init, so Ruby code reading or assigning it
 * sees what the engine published. The compiler reads $&, $1, $` and $'
 * through $~ (MatchData#__group and friends below), so a scope that reads
 * them has seen its MatchData, which is then kept intact (match_data_new). */
static void
set_last_match(mrb_state *mrb, mrb_value md)
{
  mrb_vm_svar_set(mrb, MRB_SVAR_BACKREF, md);
}

static mrb_value
last_match(mrb_state *mrb)
{
  return mrb_vm_svar_get(mrb, MRB_SVAR_BACKREF);
}

static mrb_value
backref_gv_get(mrb_state *mrb)
{
  mrb_value md = last_match(mrb);
  match_data_expose(mrb, md);
  return md;
}

/* $~ = v: nil or a MatchData, as in CRuby */
static void
backref_gv_set(mrb_state *mrb, mrb_value v)
{
  if (!mrb_nil_p(v) && !(mrb_data_p(v) && DATA_TYPE(v) == &match_data_type)) {
    mrb_raisef(mrb, E_TYPE_ERROR, "wrong argument type %C (expected MatchData)", mrb_obj_class(mrb, v));
  }
  match_data_expose(mrb, v);
  set_last_match(mrb, v);
}

/* the whole match: MatchData or nil, and $~ follows */
static mrb_value
regexp_match_at(mrb_state *mrb, mrb_value re_obj, mrb_value str, mrb_int cpos, mrb_bool reuse)
{
  picorb_regexp *re = get_regexp(mrb, re_obj);
  int32_t caps[PICORB_RX_MAX_NSAVE];
  mrb_value md = mrb_nil_value();
  mrb_bool bytes;
  if (regexp_run(mrb, re, str, cpos, caps, FALSE, &bytes)) {
    md = match_data_new(mrb, re_obj, str, caps, (int)re->prog[1], bytes, reuse);
  }
  set_last_match(mrb, md);
  return md;
}

/* no match, for what is no String: $~ is nil after it, as after any other */
static void
clear_last_match(mrb_state *mrb)
{
  set_last_match(mrb, mrb_nil_value());
}

/* What match answers: md, or with a block what the block returns for it.
 * The block takes the place of this frame (mrb_yield_cont()), so that no C
 * frame is between it and the caller. */
static mrb_value
match_result(mrb_state *mrb, mrb_value md, mrb_value blk)
{
  match_data_expose(mrb, md);
  if (mrb_nil_p(blk) || mrb_nil_p(md)) return md;
  struct RClass *tc;
  mrb_value self = mrb_proc_get_self(mrb, mrb_proc_ptr(blk), &tc);
  return mrb_yield_cont(mrb, blk, self, 1, &md);
}

/* yes or no, without capture positions */
static mrb_bool
regexp_test_at(mrb_state *mrb, mrb_value re_obj, mrb_value str, mrb_int cpos)
{
  picorb_regexp *re = get_regexp(mrb, re_obj);
  int32_t caps[PICORB_RX_MAX_NSAVE];
  return regexp_run(mrb, re, str, cpos, caps, TRUE, NULL);
}

/* the offset (character, or byte for a match by byte) of byte offset
 * boff in the subject of md */
static mrb_value
md_offset_value(mrb_state *mrb, mrb_value str, const picorb_match_data *md, int32_t boff)
{
  if (md->bytes) return mrb_int_value(mrb, (mrb_int)boff);
  long c = picorb_utf8_byte_to_char((const uint8_t *)RSTRING_PTR(str), (size_t)RSTRING_LEN(str), boff);
  return mrb_int_value(mrb, (mrb_int)c);
}

/* the offset where the match starts, or nil; $~ follows */
static mrb_value
regexp_index_of(mrb_state *mrb, mrb_value re_obj, mrb_value str)
{
  mrb_value md = regexp_match_at(mrb, re_obj, str, 0, TRUE);
  if (mrb_nil_p(md)) return md;
  picorb_match_data *m = get_match_data(mrb, md);
  return md_offset_value(mrb, str, m, m->caps[0]);
}

/* The String a match target stands for: a Symbol matches its name, as
   in CRuby (`/a/.match(:a)`, `/a/ =~ :a`). Anything else must be a String. */
static mrb_value
regexp_target_str(mrb_state *mrb, mrb_value obj)
{
  if (mrb_symbol_p(obj)) return mrb_sym_str(mrb, mrb_symbol(obj));
  mrb_ensure_string_type(mrb, obj);
  return obj;
}

/* Regexp#match(str, pos = 0) -> MatchData or nil */
static mrb_value
mrb_regexp_match(mrb_state *mrb, mrb_value self)
{
  mrb_value str, blk;
  mrb_int pos = 0;
  mrb_get_args(mrb, "o|i&", &str, &pos, &blk);
  if (mrb_nil_p(str)) {
    clear_last_match(mrb);
    return mrb_nil_value();
  }
  str = regexp_target_str(mrb, str);
  return match_result(mrb, regexp_match_at(mrb, self, str, pos, FALSE), blk);
}

/* Regexp#match?(str, pos = 0) -> true or false */
static mrb_value
mrb_regexp_match_p(mrb_state *mrb, mrb_value self)
{
  mrb_value str;
  mrb_int pos = 0;
  mrb_get_args(mrb, "o|i", &str, &pos);
  if (mrb_nil_p(str)) return mrb_false_value();
  str = regexp_target_str(mrb, str);
  return mrb_bool_value(regexp_test_at(mrb, self, str, pos));
}

/* Regexp#===(obj) -> true or false; a non-String is false */
static mrb_value
mrb_regexp_eqq(mrb_state *mrb, mrb_value self)
{
  mrb_value obj;
  mrb_get_args(mrb, "o", &obj);
  if (mrb_symbol_p(obj)) obj = mrb_sym_str(mrb, mrb_symbol(obj));
  if (!mrb_string_p(obj)) {
    clear_last_match(mrb);
    return mrb_false_value();
  }
  return mrb_bool_value(!mrb_nil_p(regexp_match_at(mrb, self, obj, 0, TRUE)));
}

/* Regexp#=~(str) -> Integer or nil */
static mrb_value
mrb_regexp_match_op(mrb_state *mrb, mrb_value self)
{
  mrb_value str;
  mrb_get_args(mrb, "o", &str);
  if (mrb_nil_p(str)) {
    clear_last_match(mrb);
    return mrb_nil_value();
  }
  str = regexp_target_str(mrb, str);
  return regexp_index_of(mrb, self, str);
}

/* Regexp#source -> String */
static mrb_value
mrb_regexp_source(mrb_state *mrb, mrb_value self)
{
  get_regexp(mrb, self);
  return mrb_iv_get(mrb, self, MRB_IVSYM(source));
}

/* Regexp#to_s -> "(?mix-:source)" */
static mrb_value
mrb_regexp_to_s(mrb_state *mrb, mrb_value self)
{
  picorb_regexp *re = get_regexp(mrb, self);
  char prefix[8];
  int n = picorb_rx_to_s_prefix(re->options, prefix);
  mrb_value source = mrb_iv_get(mrb, self, MRB_IVSYM(source));
  mrb_value result = mrb_str_new(mrb, prefix, n);
  mrb_str_cat_str(mrb, result, source);
  return mrb_str_cat_lit(mrb, result, ")");
}

/* Regexp#inspect -> "/source/mixn" */
static mrb_value
mrb_regexp_inspect(mrb_state *mrb, mrb_value self)
{
  picorb_regexp *re = get_regexp(mrb, self);
  char letters[5];
  int n = picorb_rx_letters(re->options, letters);
  mrb_value source = mrb_iv_get(mrb, self, MRB_IVSYM(source));
  mrb_value result = mrb_str_new_lit(mrb, "/");
  mrb_str_cat_str(mrb, result, source);
  mrb_str_cat_lit(mrb, result, "/");
  return mrb_str_cat(mrb, result, letters, (size_t)n);
}

/* Regexp#casefold? -> true or false */
static mrb_value
mrb_regexp_casefold_p(mrb_state *mrb, mrb_value self)
{
  picorb_regexp *re = get_regexp(mrb, self);
  return mrb_bool_value((re->options & PICORB_RX_IGNORECASE) != 0);
}

/* Regexp#options -> Integer */
static mrb_value
mrb_regexp_options(mrb_state *mrb, mrb_value self)
{
  picorb_regexp *re = get_regexp(mrb, self);
  return mrb_int_value(mrb, re->options);
}

/* ---- MatchData ---- */

static mrb_value
md_string(mrb_state *mrb, mrb_value self)
{
  return mrb_iv_get(mrb, self, MRB_IVSYM(string));
}

/* len bytes of str from byte b, binary when str is */
static mrb_value
str_piece(mrb_state *mrb, mrb_value str, mrb_int b, mrb_int len)
{
  mrb_value piece = mrb_str_new(mrb, RSTRING_PTR(str) + b, len);
  RSTR_ENC_COPY(mrb_str_ptr(piece), mrb_str_ptr(str));
  return piece;
}

/* the text of group idx, or nil when the group did not take part */
static mrb_value
md_group(mrb_state *mrb, mrb_value self, picorb_match_data *md, mrb_int idx)
{
  int32_t b = md->caps[2 * idx], e = md->caps[2 * idx + 1];
  if (b < 0) return mrb_nil_value();
  mrb_value str = md_string(mrb, self);
  return str_piece(mrb, str, b, e - b);
}

/* the offset of byte offset boff in the subject, as md reports offsets */
static mrb_value
md_char_offset(mrb_state *mrb, mrb_value self, const picorb_match_data *md, int32_t boff)
{
  return md_offset_value(mrb, md_string(mrb, self), md, boff);
}

/* group index from an argument: negative counts from the end;
 * out of range is nil for [] and IndexError for begin/end */
static mrb_bool
md_index(picorb_match_data *md, mrb_int *idx)
{
  mrb_int n = md->nsave / 2;
  if (*idx < 0) *idx += n;
  return 0 <= *idx && *idx < n;
}

static mrb_value pattern_regexp(mrb_state *mrb, mrb_value pattern);

/* @regexp of a MatchData. A sub or gsub with a String pattern finds it
 * with no Regexp (sub_literal) and leaves the String there; the Regexp
 * is made from it here, the first time something asks. A frozen
 * MatchData keeps the String and makes the Regexp on each call. */
static mrb_value
md_regexp(mrb_state *mrb, mrb_value self)
{
  mrb_value re = mrb_iv_get(mrb, self, MRB_IVSYM(regexp));
  if (mrb_string_p(re)) {
    re = pattern_regexp(mrb, re);
    if (!mrb_frozen_p(mrb_basic_ptr(self))) {
      mrb_iv_set(mrb, self, MRB_IVSYM(regexp), re);
    }
  }
  return re;
}

/* the group an argument stands for: an Integer index (negative
 * counts from the end) or a String or Symbol group name. false when
 * an index is out of range; IndexError on a name the pattern does not
 * have. */
static mrb_bool
md_resolve(mrb_state *mrb, mrb_value self, picorb_match_data *md, mrb_value arg, mrb_int *idx)
{
  const char *name;
  mrb_int nlen;
  if (mrb_symbol_p(arg)) {
    name = mrb_sym_name_len(mrb, mrb_symbol(arg), &nlen);
  } else if (mrb_string_p(arg)) {
    name = RSTRING_PTR(arg);
    nlen = RSTRING_LEN(arg);
  } else {
    *idx = mrb_as_int(mrb, arg);
    return md_index(md, idx);
  }
  /* A String pattern has no named group, and a long one makes no Regexp
   * (pattern too large): answer without one */
  int g = -1;
  if (!mrb_string_p(mrb_iv_get(mrb, self, MRB_IVSYM(regexp)))) {
    picorb_regexp *re = get_regexp(mrb, md_regexp(mrb, self));
    g = picorb_rx_group_named(re->prog, md->caps, (const uint8_t *)name, (size_t)nlen);
  }
  if (g < 0) mrb_raisef(mrb, E_INDEX_ERROR, "undefined group name reference: %l", name, (size_t)nlen);
  *idx = g;
  return TRUE;
}

/* MatchData#[](idx_or_name) -> String or nil */
static mrb_value
mrb_match_data_aref(mrb_state *mrb, mrb_value self)
{
  mrb_value arg;
  mrb_int idx;
  mrb_get_args(mrb, "o", &arg);
  picorb_match_data *md = get_match_data(mrb, self);
  if (!md_resolve(mrb, self, md, arg, &idx)) return mrb_nil_value();
  return md_group(mrb, self, md, idx);
}

/* groups from..nsave/2-1 as an Array */
static mrb_value
md_groups(mrb_state *mrb, mrb_value self, mrb_int from)
{
  picorb_match_data *md = get_match_data(mrb, self);
  mrb_int n = md->nsave / 2;
  mrb_value ary = mrb_ary_new_capa(mrb, n - from);
  for (mrb_int i = from; i < n; i++) {
    mrb_ary_push(mrb, ary, md_group(mrb, self, md, i));
  }
  return ary;
}

/* Regexp.last_match(group = nil) -> the MatchData of the calling scope's
 * last match, or that group of it */
static mrb_value
mrb_regexp_s_last_match(mrb_state *mrb, mrb_value klass)
{
  mrb_value arg;
  mrb_int idx;
  mrb_int argc = mrb_get_args(mrb, "|o", &arg);
  mrb_value md = last_match(mrb);
  if (argc == 0) match_data_expose(mrb, md);
  if (argc == 0 || mrb_nil_p(md)) return md;
  picorb_match_data *m = get_match_data(mrb, md);
  if (!md_resolve(mrb, md, m, arg, &idx)) return mrb_nil_value();
  return md_group(mrb, md, m, idx);
}

/* MatchData#to_a -> Array */
static mrb_value
mrb_match_data_to_a(mrb_state *mrb, mrb_value self)
{
  return md_groups(mrb, self, 0);
}

/* MatchData#captures -> Array of the groups after 0 */
static mrb_value
mrb_match_data_captures(mrb_state *mrb, mrb_value self)
{
  return md_groups(mrb, self, 1);
}

/* MatchData#length, #size -> Integer */
static mrb_value
mrb_match_data_length(mrb_state *mrb, mrb_value self)
{
  picorb_match_data *md = get_match_data(mrb, self);
  return mrb_int_value(mrb, md->nsave / 2);
}

/* MatchData#string -> the frozen subject */
static mrb_value
mrb_match_data_string(mrb_state *mrb, mrb_value self)
{
  get_match_data(mrb, self);
  return md_string(mrb, self);
}

/* MatchData#regexp -> Regexp */
static mrb_value
mrb_match_data_regexp(mrb_state *mrb, mrb_value self)
{
  get_match_data(mrb, self);
  return md_regexp(mrb, self);
}

/* MatchData#pre_match -> String before the match */
static mrb_value
mrb_match_data_pre_match(mrb_state *mrb, mrb_value self)
{
  picorb_match_data *md = get_match_data(mrb, self);
  mrb_value str = md_string(mrb, self);
  return str_piece(mrb, str, 0, md->caps[0]);
}

/* MatchData#post_match -> String after the match */
static mrb_value
mrb_match_data_post_match(mrb_state *mrb, mrb_value self)
{
  picorb_match_data *md = get_match_data(mrb, self);
  mrb_value str = md_string(mrb, self);
  int32_t e = md->caps[1];
  return str_piece(mrb, str, e, RSTRING_LEN(str) - e);
}

/* the group of begin, end, offset and byteoffset: IndexError when out of
 * range, and for a negative number, which only [] counts from the end */
static mrb_int
md_offset_index(mrb_state *mrb, mrb_value self, picorb_match_data *md)
{
  mrb_value arg;
  mrb_int idx;
  mrb_get_args(mrb, "o", &arg);
  mrb_bool named = mrb_symbol_p(arg) || mrb_string_p(arg);
  if ((!named && mrb_as_int(mrb, arg) < 0) || !md_resolve(mrb, self, md, arg, &idx)) {
    mrb_raisef(mrb, E_INDEX_ERROR, "index %v out of matches", arg);
  }
  return idx;
}

/* MatchData#begin(idx_or_name) -> character offset or nil */
static mrb_value
mrb_match_data_begin(mrb_state *mrb, mrb_value self)
{
  picorb_match_data *md = get_match_data(mrb, self);
  mrb_int idx = md_offset_index(mrb, self, md);
  int32_t b = md->caps[2 * idx];
  if (b < 0) return mrb_nil_value();
  return md_char_offset(mrb, self, md, b);
}

/* MatchData#end(idx_or_name) -> character offset or nil */
static mrb_value
mrb_match_data_end(mrb_state *mrb, mrb_value self)
{
  picorb_match_data *md = get_match_data(mrb, self);
  mrb_int idx = md_offset_index(mrb, self, md);
  int32_t e = md->caps[2 * idx + 1];
  if (e < 0) return mrb_nil_value();
  return md_char_offset(mrb, self, md, e);
}

/* MatchData#offset(idx_or_name) -> [begin, end], [nil, nil] for a group
 * that took no part in the match */
static mrb_value
mrb_match_data_offset(mrb_state *mrb, mrb_value self)
{
  picorb_match_data *md = get_match_data(mrb, self);
  mrb_int idx = md_offset_index(mrb, self, md);
  mrb_value pair[2] = { mrb_nil_value(), mrb_nil_value() };
  if (0 <= md->caps[2 * idx]) {
    pair[0] = md_char_offset(mrb, self, md, md->caps[2 * idx]);
    pair[1] = md_char_offset(mrb, self, md, md->caps[2 * idx + 1]);
  }
  return mrb_ary_new_from_values(mrb, 2, pair);
}

/* MatchData#to_s -> the whole match */
static mrb_value
mrb_match_data_to_s(mrb_state *mrb, mrb_value self)
{
  picorb_match_data *md = get_match_data(mrb, self);
  return md_group(mrb, self, md, 0);
}

/* MatchData#inspect -> #<MatchData "ab" 1:"a" 2:nil> */
static mrb_value
mrb_match_data_inspect(mrb_state *mrb, mrb_value self)
{
  picorb_match_data *md = get_match_data(mrb, self);
  mrb_value result = mrb_str_new_lit(mrb, "#<MatchData ");
  mrb_str_cat_str(mrb, result, mrb_inspect(mrb, md_group(mrb, self, md, 0)));
  mrb_int n = md->nsave / 2;
  for (mrb_int i = 1; i < n; i++) {
    char buf[16];
    int len = snprintf(buf, sizeof(buf), " %d:", (int)i);
    mrb_str_cat(mrb, result, buf, (size_t)len);
    mrb_str_cat_str(mrb, result, mrb_inspect(mrb, md_group(mrb, self, md, i)));
  }
  return mrb_str_cat_lit(mrb, result, ">");
}

/* ---- String ---- */

/* the Regexp an argument stands for: a String is compiled */
static mrb_value
ensure_regexp(mrb_state *mrb, mrb_value pattern)
{
  if (regexp_p(mrb, pattern)) return pattern;
  if (mrb_string_p(pattern)) {
    mrb_bool binary = RSTR_BINARY_P(mrb_str_ptr(pattern));
    return regexp_new(mrb, RSTRING_PTR(pattern), RSTRING_LEN(pattern), binary ? PICORB_RX_FIXEDENCODING : 0, binary);
  }
  mrb_raisef(mrb, E_TYPE_ERROR, "wrong argument type %C (expected Regexp)", mrb_obj_class(mrb, pattern));
  return mrb_nil_value();
}

/* String#match(pattern, pos = 0) -> MatchData or nil */
static mrb_value
mrb_string_match(mrb_state *mrb, mrb_value self)
{
  mrb_value pattern, blk;
  mrb_int pos = 0;
  mrb_get_args(mrb, "o|i&", &pattern, &pos, &blk);
  return match_result(mrb, regexp_match_at(mrb, ensure_regexp(mrb, pattern), self, pos, FALSE), blk);
}

/* String#match?(pattern, pos = 0) -> true or false */
static mrb_value
mrb_string_match_p(mrb_state *mrb, mrb_value self)
{
  mrb_value pattern;
  mrb_int pos = 0;
  mrb_get_args(mrb, "o|i", &pattern, &pos);
  return mrb_bool_value(regexp_test_at(mrb, ensure_regexp(mrb, pattern), self, pos));
}

/* String#=~(pattern) -> Integer or nil */
static mrb_value
mrb_string_match_op(mrb_state *mrb, mrb_value self)
{
  mrb_value pattern;
  mrb_get_args(mrb, "o", &pattern);
  return regexp_index_of(mrb, ensure_regexp(mrb, pattern), self);
}

/* A Symbol matches as the String of its name, as in CRuby. */
static mrb_value
sym_str(mrb_state *mrb, mrb_value self)
{
  return mrb_sym_str(mrb, mrb_symbol(self));
}

/* Symbol#=~(pattern) -> Integer or nil */
static mrb_value
mrb_symbol_match_op(mrb_state *mrb, mrb_value self)
{
  mrb_value pattern;
  mrb_get_args(mrb, "o", &pattern);
  return regexp_index_of(mrb, ensure_regexp(mrb, pattern), sym_str(mrb, self));
}

/* Symbol#match(pattern, pos = 0) -> MatchData or nil */
static mrb_value
mrb_symbol_match(mrb_state *mrb, mrb_value self)
{
  mrb_value pattern, blk;
  mrb_int pos = 0;
  mrb_get_args(mrb, "o|i&", &pattern, &pos, &blk);
  return match_result(mrb, regexp_match_at(mrb, ensure_regexp(mrb, pattern), sym_str(mrb, self), pos, FALSE), blk);
}

/* Symbol#match?(pattern, pos = 0) -> true or false */
static mrb_value
mrb_symbol_match_p(mrb_state *mrb, mrb_value self)
{
  mrb_value pattern;
  mrb_int pos = 0;
  mrb_get_args(mrb, "o|i", &pattern, &pos);
  return mrb_bool_value(regexp_test_at(mrb, ensure_regexp(mrb, pattern), sym_str(mrb, self), pos));
}

/* ---- sub, gsub, scan, split, start_with?, slice! ----
 *
 * These publish $~ to the scope that called them, which a C method does
 * and a Ruby one cannot (its own frame would own the slot), so every form
 * is here. mrblib/regexp.rb keeps the Ruby forms for mruby/c, over the
 * __bmatch, __sub, __scan and __split primitives below. */

/* Run re over str from byte offset bpos; *bytes says how the match ran. */
static mrb_bool
regexp_run_bytes(mrb_state *mrb, picorb_regexp *re, mrb_value str, mrb_int bpos, int32_t *caps, mrb_bool first_only, mrb_bool *bytes)
{
  size_t len = (size_t)RSTRING_LEN(str);
  mrb_bool by = regexp_bytes_p(mrb, re, str);
  if (bytes) *bytes = by;
  if (bpos < 0 || (size_t)bpos > len) return FALSE;
  mrb_bool hit = regex_exec(re->prog, (const uint8_t *)RSTRING_PTR(str), len, (size_t)bpos, caps, first_only, by, re->scratch);
  if (!hit) regexp_check_exec(mrb, re);
  return hit;
}

/* Regexp#__bmatch(str, byte_pos) -> MatchData or nil */
static mrb_value
mrb_regexp_bmatch(mrb_state *mrb, mrb_value self)
{
  mrb_value str;
  mrb_int bpos;
  mrb_get_args(mrb, "Si", &str, &bpos);
  picorb_regexp *re = get_regexp(mrb, self);
  int32_t caps[PICORB_RX_MAX_NSAVE];
  mrb_bool bytes;
  if (!regexp_run_bytes(mrb, re, str, bpos, caps, FALSE, &bytes)) return mrb_nil_value();
  mrb_value md = match_data_new(mrb, self, str, caps, (int)re->prog[1], bytes, FALSE);
  match_data_expose(mrb, md);
  return md;
}

/* Regexp#__smatch(str, byte_pos, anchored, fixed_anchor) -> MatchData or
 * nil, for StringScanner (picoruby-strscan). anchored matches at byte_pos
 * only. Without fixed_anchor the match runs on str from byte_pos on, as
 * if it began there: \A and ^ match at byte_pos and a lookbehind sees
 * nothing before it. The MatchData is over the whole of str either way,
 * and $~ is left as it is. */
static mrb_value
mrb_regexp_smatch(mrb_state *mrb, mrb_value self)
{
  mrb_value str;
  mrb_int bpos;
  mrb_bool anchored, fixed;
  mrb_get_args(mrb, "Sibb", &str, &bpos, &anchored, &fixed);
  picorb_regexp *re = get_regexp(mrb, self);
  size_t len = (size_t)RSTRING_LEN(str);
  if (bpos < 0 || (size_t)bpos > len) return mrb_nil_value();
  mrb_bool by = regexp_bytes_p(mrb, re, str);
  size_t off = fixed ? 0 : (size_t)bpos;
  int32_t caps[PICORB_RX_MAX_NSAVE];
  const uint8_t *s = (const uint8_t *)RSTRING_PTR(str);
  if (!regex_exec_at(re->prog, s + off, len - off, (size_t)bpos - off, caps, FALSE, by, anchored, re->scratch)) {
    regexp_check_exec(mrb, re);
    return mrb_nil_value();
  }
  int nsave = (int)re->prog[1];
  for (int i = 0; i < nsave; i++) {
    if (caps[i] >= 0) caps[i] += (int32_t)off;
  }
  mrb_value md = match_data_new(mrb, self, str, caps, nsave, by, FALSE);
  match_data_expose(mrb, md);
  return md;
}

/* Regexp#__bytes? -> the pattern was compiled by byte (n, or a binary
 * pattern String) */
static mrb_value
mrb_regexp_bytes_p(mrb_state *mrb, mrb_value self)
{
  return mrb_bool_value((regex_prog_flags(get_regexp(mrb, self)->prog) & (int)REGEX_BYTES) != 0);
}

/* Regexp#__has_high? -> the pattern spelled a byte, character or escape
 * past 0x7F */
static mrb_value
mrb_regexp_has_high_p(mrb_state *mrb, mrb_value self)
{
  return mrb_bool_value((regex_prog_flags(get_regexp(mrb, self)->prog) & (int)REGEX_HAS_HIGH) != 0);
}

/* MatchData#__bytes? -> the match ran by byte, and begin, end and
 * offset are byte offsets */
static mrb_value
mrb_match_data_bytes_p(mrb_state *mrb, mrb_value self)
{
  return mrb_bool_value(get_match_data(mrb, self)->bytes);
}

/* MatchData#__literal? -> a sub or gsub with a String pattern made it,
 * and it has the String in place of a Regexp (see md_regexp): the
 * pattern has no named group */
static mrb_value
mrb_match_data_literal_p(mrb_state *mrb, mrb_value self)
{
  get_match_data(mrb, self);
  return mrb_bool_value(mrb_string_p(mrb_iv_get(mrb, self, MRB_IVSYM(regexp))));
}

/* String#__binary? -> the String is binary (String#b) */
static mrb_value
mrb_string_binary_p(mrb_state *mrb, mrb_value self)
{
  return mrb_bool_value(RSTR_BINARY_P(mrb_str_ptr(self)));
}

/* String#__has_high? -> the String holds a byte past 0x7F */
static mrb_value
mrb_string_has_high_p(mrb_state *mrb, mrb_value self)
{
  return mrb_bool_value(str_has_high(self));
}

/* MatchData#byteoffset(idx_or_name) -> [begin, end] in bytes, [nil, nil]
 * for a group that took no part in the match */
static mrb_value
mrb_match_data_byteoffset(mrb_state *mrb, mrb_value self)
{
  picorb_match_data *md = get_match_data(mrb, self);
  mrb_int idx = md_offset_index(mrb, self, md);
  mrb_value pair[2] = { mrb_nil_value(), mrb_nil_value() };
  if (0 <= md->caps[2 * idx]) {
    pair[0] = mrb_int_value(mrb, md->caps[2 * idx]);
    pair[1] = mrb_int_value(mrb, md->caps[2 * idx + 1]);
  }
  return mrb_ary_new_from_values(mrb, 2, pair);
}

typedef struct {
  mrb_state *mrb;
  mrb_value out;      /* the String or Array being built */
  mrb_value subject;  /* the String scanned */
} build_ctx;

static void
emit_to_str(void *p, const uint8_t *s, size_t n)
{
  build_ctx *c = (build_ctx *)p;
  mrb_str_cat(c->mrb, c->out, (const char *)s, n);
}

/* Regexp.escape(str) -> String */
static mrb_value
mrb_regexp_escape(mrb_state *mrb, mrb_value self)
{
  mrb_value str;
  mrb_get_args(mrb, "S", &str);
  build_ctx c = { mrb, mrb_str_new_capa(mrb, RSTRING_LEN(str)), str };
  picorb_rx_escape((const uint8_t *)RSTRING_PTR(str), (size_t)RSTRING_LEN(str), emit_to_str, &c);
  return c.out;
}

/* The Regexp a pattern argument of sub, gsub and scan stands for: a
 * String matches itself, so it is escaped first. */
static mrb_value
pattern_regexp(mrb_state *mrb, mrb_value pattern)
{
  if (regexp_p(mrb, pattern)) return pattern;
  if (mrb_string_p(pattern)) {
    build_ctx c = { mrb, mrb_str_new_capa(mrb, RSTRING_LEN(pattern)), pattern };
    picorb_rx_escape((const uint8_t *)RSTRING_PTR(pattern), (size_t)RSTRING_LEN(pattern), emit_to_str, &c);
    mrb_bool binary = RSTR_BINARY_P(mrb_str_ptr(pattern));
    return regexp_new(mrb, RSTRING_PTR(c.out), RSTRING_LEN(c.out), binary ? PICORB_RX_FIXEDENCODING : 0, binary);
  }
  mrb_raisef(mrb, E_TYPE_ERROR, "wrong argument type %C (expected Regexp)", mrb_obj_class(mrb, pattern));
  return mrb_nil_value();
}

/* The encoding of out, which sub or gsub made of self and repl: that of
 * self, unless repl alone has bytes past 0x7F. With such bytes in both and
 * one of them binary, which CRuby refuses, out is binary. */
static void
sub_result_encoding(mrb_value out, mrb_value self, mrb_value repl)
{
  mrb_bool self_binary = RSTR_BINARY_P(mrb_str_ptr(self));
  mrb_bool repl_binary = RSTR_BINARY_P(mrb_str_ptr(repl));
  mrb_bool binary = self_binary;
  if (self_binary != repl_binary && str_has_high(repl)) {
    binary = repl_binary || str_has_high(self);
  }
  if (binary) RSTR_ENCODING_SET(mrb_str_ptr(out), MRB_STR_ENCODING_BINARY);
}

/* sub / gsub with a String replacement: the new String, or nil without a
 * match; $~ follows */
static mrb_value
sub_string(mrb_state *mrb, mrb_value self, mrb_value re_obj, mrb_value repl, mrb_bool global)
{
  picorb_regexp *re = get_regexp(mrb, re_obj);
  mrb_bool bytes = regexp_bytes_p(mrb, re, self);
  build_ctx c = { mrb, mrb_str_new_capa(mrb, RSTRING_LEN(self)), self };
  int32_t last[PICORB_RX_MAX_NSAVE];
  const uint8_t *bad_name = NULL;
  size_t bad_len = 0;
  int n = picorb_rx_sub(re->prog, re->scratch, (const uint8_t *)RSTRING_PTR(self), (size_t)RSTRING_LEN(self),
                        (const uint8_t *)RSTRING_PTR(repl), (size_t)RSTRING_LEN(repl), global, bytes, last,
                        emit_to_str, &c, &bad_name, &bad_len);
  if (n < 0) {
    mrb_raisef(mrb, E_INDEX_ERROR, "undefined group name reference: %l", (const char *)bad_name, bad_len);
  }
  regexp_check_exec(mrb, re);
  set_last_match(mrb, n ? match_data_new(mrb, re_obj, self, last, (int)re->prog[1], bytes, TRUE) : mrb_nil_value());
  if (!n) return mrb_nil_value();
  sub_result_encoding(c.out, self, repl);
  return c.out;
}

/* The first occurrence of needle (nlen > 0) in s at byte offset pos or
 * after it, or -1 */
static mrb_int
literal_find(const char *s, mrb_int len, mrb_int pos, const char *needle, mrb_int nlen)
{
  while (pos + nlen <= len) {
    const char *p = (const char *)memchr(s + pos, needle[0], (size_t)(len - nlen + 1 - pos));
    if (!p) return -1;
    mrb_int at = (mrb_int)(p - s);
    if (memcmp(p, needle, (size_t)nlen) == 0) return at;
    pos = at + 1;
  }
  return -1;
}

/* sub / gsub of a String pattern with a String replacement, without a
 * Regexp: the pattern matches itself, so a byte search finds what the
 * engine would. Only where the result is the same: a pattern that is not
 * empty, a replacement with no backslash (no \0, \1 or \k<name> to
 * expand), and a pattern and a subject that are both valid UTF-8 (in
 * valid UTF-8 a match of the bytes starts and ends on characters; a
 * String of broken bytes, such as a byteslice in a character, can match
 * in a character). mrb_str_valid_encoding_p() keeps its answer on the
 * String, so a String is read for it once at most. Answers
 * undef where it does not apply, so the caller takes the Regexp path;
 * otherwise the new String, or nil without a match. $~ follows, with the
 * pattern String as its regexp until something asks (md_regexp). */
static mrb_value
sub_literal(mrb_state *mrb, mrb_value self, mrb_value pattern, mrb_value repl, mrb_bool global)
{
  mrb_int plen = RSTRING_LEN(pattern);
  mrb_int rlen = RSTRING_LEN(repl);
  if (plen == 0 || RSTR_BINARY_P(mrb_str_ptr(pattern)) || RSTR_BINARY_P(mrb_str_ptr(self)) ||
      memchr(RSTRING_PTR(repl), '\\', (size_t)rlen) != NULL ||
      !mrb_str_valid_encoding_p(mrb, pattern) || !mrb_str_valid_encoding_p(mrb, self)) {
    return mrb_undef_value();
  }
  const char *s = RSTRING_PTR(self);
  mrb_int len = RSTRING_LEN(self);
  mrb_int at = literal_find(s, len, 0, RSTRING_PTR(pattern), plen);
  if (at < 0) {
    set_last_match(mrb, mrb_nil_value());
    return mrb_nil_value();
  }
  mrb_value out = mrb_str_new_capa(mrb, len);
  mrb_int last = 0, found = at;
  while (at >= 0) {
    mrb_str_cat(mrb, out, s + last, at - last);
    mrb_str_cat(mrb, out, RSTRING_PTR(repl), rlen);
    found = at;
    last = at + plen;
    if (!global) break;
    at = literal_find(s, len, last, RSTRING_PTR(pattern), plen);
  }
  mrb_str_cat(mrb, out, s + last, len - last);
  sub_result_encoding(out, self, repl);
  int32_t caps[2] = { (int32_t)found, (int32_t)(found + plen) };
  /* a frozen copy, so that a change to the caller's String later does
   * not change $~.regexp */
  mrb_value pat = pattern;
  if (!mrb_frozen_p(mrb_basic_ptr(pattern))) {
    pat = mrb_str_dup(mrb, pattern);
    mrb_obj_freeze(mrb, pat);
  }
  set_last_match(mrb, match_data_new(mrb, pat, self, caps, 2, FALSE, TRUE));
  return out;
}

/* String#__sub(re, replacement, global) -> String, or nil without a match */
static mrb_value
mrb_string_sub_c(mrb_state *mrb, mrb_value self)
{
  mrb_value re_obj, repl;
  mrb_bool global;
  mrb_get_args(mrb, "oSb", &re_obj, &repl, &global);
  return sub_string(mrb, self, re_obj, repl, global);
}

/* Runs the Ruby method `mid` that `c` has, whatever the class of self may
 * define under that name, on self and on this very frame, in place of
 * the C method that is running, with `argv` as its arguments and `blk` as
 * its block. This is how Kernel#send reaches a Ruby method (exec_irep()
 * in vm.c, through mrb_exec_irep()), with one difference: the proc is a
 * copy of the method's that owns no scope, neither MRB_PROC_SCOPE nor an
 * env, so the frame holds no special-variable slot of its own and a
 * match or a `$~ = md` in it writes to the scope that called sub or gsub, as
 * the C method would have (svar_scopeless_frame_p() in vm.c, the frame
 * of a nested mrb_load_string()). With `scope`, the copy owns one, as the
 * method does, and the $~ of the caller stays as it is.
 *
 * The forms that run Ruby code, a block or a Hash lookup, go this way
 * rather than through mrb_yield() so that the block runs in the calling
 * mrb_vm_exec with no C frame between: a task cannot switch, sleep or
 * pass across a C function boundary (mrb_task_across_c_boundary()), and
 * a block that does so would raise or hold the whole VM. */
static mrb_value
exec_ruby_loop(mrb_state *mrb, struct RClass *c, mrb_value self, mrb_sym mid, mrb_int argc, const mrb_value *argv, mrb_value blk, mrb_bool scope)
{
  mrb_method_t m = mrb_method_search_vm(mrb, &c, mid);
  if (MRB_METHOD_UNDEF_P(m) || MRB_METHOD_CFUNC_P(m)) {
    return mrb_funcall_with_block(mrb, self, mid, argc, argv, blk);
  }
  const struct RProc *body = MRB_METHOD_PROC(m);
  if (MRB_PROC_ALIAS_P(body)) body = body->upper;
  mrb_value args[4];
  mrb_assert(argc <= 4);
  for (mrb_int i = 0; i < argc; i++) args[i] = argv[i];   /* argv may be this frame's stack */
  struct RProc *p = mrb_proc_new(mrb, body->body.irep);
  p->flags |= MRB_PROC_STRICT;
  if (scope) p->flags |= MRB_PROC_SCOPE;
  mrb_stack_extend(mrb, argc + 2);   /* self, args, block */
  mrb_callinfo *ci = mrb->c->ci;
  for (mrb_int i = 0; i < argc; i++) ci->stack[1 + i] = args[i];
  ci->stack[1 + argc] = blk;
  ci->n = (uint8_t)argc;
  ci->kw = 0;
  return mrb_exec_irep(mrb, self, p);
}

/* Enumerable#grep is Ruby in mruby (__grep here), so its === set the $~ of
 * its own scope, and the block it calls did not see the match. Run on this
 * frame (see exec_ruby_loop()), it sets that of its caller. Without a
 * block it keeps the scope of its own, as CRuby leaves $~ alone then. */
static mrb_value
mrb_enum_grep(mrb_state *mrb, mrb_value self)
{
  mrb_value pattern, blk;
  mrb_get_args(mrb, "o&", &pattern, &blk);
  return exec_ruby_loop(mrb, mrb_module_get_id(mrb, MRB_SYM(Enumerable)), self, MRB_SYM(__grep), 1, &pattern, blk, mrb_nil_p(blk));
}

/* sub / gsub with a block or a Hash: String#__sub_loop in mrblib, run on
 * this frame (see exec_ruby_loop()). It replaces the receiver's text for
 * sub! and gsub! itself. */
static mrb_value
sub_loop(mrb_state *mrb, mrb_value self, mrb_value re_obj, mrb_value repl, mrb_value blk, mrb_bool global, mrb_bool bang)
{
  mrb_value args[4] = { re_obj, repl, mrb_bool_value(global), mrb_bool_value(bang) };
  return exec_ruby_loop(mrb, mrb->string_class, self, MRB_SYM(__sub_loop), 4, args, blk, FALSE);
}

/* String#sub(pattern, replacement), #sub(pattern, hash), #sub(pattern) { }
 * and gsub: the new String, or a copy of the receiver when nothing
 * matched. sub! and gsub! replace the receiver's text instead and answer
 * nil when nothing matched. */
static mrb_value
sub_common(mrb_state *mrb, mrb_value self, mrb_bool global, mrb_bool bang)
{
  mrb_value pattern, blk;
  const mrb_value *argv;
  mrb_int argc;
  mrb_get_args(mrb, "o*!&", &pattern, &argv, &argc, &blk);
  if (bang) mrb_check_frozen_value(mrb, self);
  mrb_value result = mrb_undef_value();
  if (argc == 1 && mrb_string_p(pattern) && mrb_string_p(argv[0])) {
    result = sub_literal(mrb, self, pattern, argv[0], global);
  }
  if (!mrb_undef_p(result)) {
    /* the byte search answered */
  }
  else if (argc == 1) {
    mrb_value re = pattern_regexp(mrb, pattern);
    mrb_value repl = argv[0];
    if (mrb_hash_p(repl)) {
      return sub_loop(mrb, self, re, repl, mrb_nil_value(), global, bang);
    }
    if (!mrb_string_p(repl)) {
      mrb_raisef(mrb, E_TYPE_ERROR, "no implicit conversion of %C into String", mrb_obj_class(mrb, repl));
    }
    result = sub_string(mrb, self, re, repl, global);
  }
  else if (argc == 0 && !mrb_nil_p(blk)) {
    return sub_loop(mrb, self, pattern_regexp(mrb, pattern), mrb_nil_value(), blk, global, bang);
  }
  else {
    mrb_raisef(mrb, E_ARGUMENT_ERROR, "wrong number of arguments (given %i, expected 2)", argc + 1);
  }
  if (bang) {
    if (mrb_nil_p(result)) return mrb_nil_value();
    return mrb_funcall_argv(mrb, self, MRB_SYM(replace), 1, &result);
  }
  return mrb_nil_p(result) ? mrb_str_dup(mrb, self) : result;
}

static mrb_value
mrb_string_sub(mrb_state *mrb, mrb_value self)
{
  return sub_common(mrb, self, FALSE, FALSE);
}

static mrb_value
mrb_string_gsub(mrb_state *mrb, mrb_value self)
{
  return sub_common(mrb, self, TRUE, FALSE);
}

static mrb_value
mrb_string_sub_bang(mrb_state *mrb, mrb_value self)
{
  return sub_common(mrb, self, FALSE, TRUE);
}

static mrb_value
mrb_string_gsub_bang(mrb_state *mrb, mrb_value self)
{
  return sub_common(mrb, self, TRUE, TRUE);
}

/* String#start_with?(*prefixes): a Regexp must match at the start, and $~
 * follows the last Regexp tried, as in CRuby. A String prefix is compared
 * here, since a build may have no start_with? of its own. */
static mrb_value
mrb_string_start_with(mrb_state *mrb, mrb_value self)
{
  const mrb_value *argv;
  mrb_int argc;
  mrb_get_args(mrb, "*!", &argv, &argc);
  for (mrb_int i = 0; i < argc; i++) {
    mrb_value pre = argv[i];
    if (regexp_p(mrb, pre)) {
      picorb_regexp *re = get_regexp(mrb, pre);
      int32_t caps[PICORB_RX_MAX_NSAVE];
      mrb_value md = mrb_nil_value();
      mrb_bool bytes = regexp_bytes_p(mrb, re, self);
      if (regex_exec_at(re->prog, (const uint8_t *)RSTRING_PTR(self), (size_t)RSTRING_LEN(self), 0, caps, FALSE, bytes, TRUE, re->scratch)) {
        md = match_data_new(mrb, pre, self, caps, (int)re->prog[1], bytes, TRUE);
      }
      else {
        regexp_check_exec(mrb, re);
      }
      set_last_match(mrb, md);
      if (!mrb_nil_p(md)) return mrb_true_value();
    }
    else if (mrb_string_p(pre)) {
      mrb_int n = RSTRING_LEN(pre);
      if (n <= RSTRING_LEN(self) && memcmp(RSTRING_PTR(self), RSTRING_PTR(pre), (size_t)n) == 0) {
        return mrb_true_value();
      }
    }
    else {
      mrb_raisef(mrb, E_TYPE_ERROR, "no implicit conversion of %C into String", mrb_obj_class(mrb, pre));
    }
  }
  return mrb_false_value();
}

/* one scan match: the text, or the Array of groups when there are any */
static void
scan_match(void *p, const int32_t *caps, int nsave)
{
  build_ctx *c = (build_ctx *)p;
  if (nsave <= 2) {
    mrb_ary_push(c->mrb, c->out, str_piece(c->mrb, c->subject, caps[0], caps[1] - caps[0]));
    return;
  }
  mrb_value groups = mrb_ary_new_capa(c->mrb, nsave / 2 - 1);
  for (int g = 1; 2 * g + 1 < nsave; g++) {
    int32_t b = caps[2 * g], e = caps[2 * g + 1];
    mrb_ary_push(c->mrb, groups, b < 0 ? mrb_nil_value() : str_piece(c->mrb, c->subject, b, e - b));
  }
  mrb_ary_push(c->mrb, c->out, groups);
}

/* every match of re in self: the text, or the Array of groups when the
 * pattern has any; $~ follows */
static mrb_value
scan_all(mrb_state *mrb, mrb_value self, mrb_value re_obj)
{
  picorb_regexp *re = get_regexp(mrb, re_obj);
  mrb_bool bytes = regexp_bytes_p(mrb, re, self);
  build_ctx c = { mrb, mrb_ary_new(mrb), self };
  int32_t last[PICORB_RX_MAX_NSAVE];
  int n = picorb_rx_scan(re->prog, re->scratch, (const uint8_t *)RSTRING_PTR(self), (size_t)RSTRING_LEN(self), bytes, last, scan_match, &c);
  regexp_check_exec(mrb, re);
  set_last_match(mrb, n ? match_data_new(mrb, re_obj, self, last, (int)re->prog[1], bytes, TRUE) : mrb_nil_value());
  return c.out;
}

/* String#__scan(re) -> Array */
static mrb_value
mrb_string_scan_c(mrb_state *mrb, mrb_value self)
{
  mrb_value re_obj;
  mrb_get_args(mrb, "o", &re_obj);
  return scan_all(mrb, self, re_obj);
}

/* String#scan(pattern) -> Array of every match. With a block each match
 * is yielded instead, $~ being that match while the block runs, and the
 * receiver comes back. The matches are read from a copy, which the block
 * cannot change. */
static mrb_value
mrb_string_scan(mrb_state *mrb, mrb_value self)
{
  mrb_value pattern, blk;
  mrb_get_args(mrb, "o&", &pattern, &blk);
  mrb_value re_obj = pattern_regexp(mrb, pattern);
  if (mrb_nil_p(blk)) return scan_all(mrb, self, re_obj);
  /* with a block: String#__scan_loop in mrblib, run on this frame */
  return exec_ruby_loop(mrb, mrb->string_class, self, MRB_SYM(__scan_loop), 1, &re_obj, blk, FALSE);
}

static void
split_piece(void *p, size_t b, size_t e)
{
  build_ctx *c = (build_ctx *)p;
  mrb_ary_push(c->mrb, c->out, str_piece(c->mrb, c->subject, (mrb_int)b, (mrb_int)(e - b)));
}

/* String#__split(re, limit) -> Array */
static mrb_value
mrb_string_split_c(mrb_state *mrb, mrb_value self)
{
  mrb_value re_obj;
  mrb_int limit;
  mrb_get_args(mrb, "oi", &re_obj, &limit);
  picorb_regexp *re = get_regexp(mrb, re_obj);
  mrb_bool bytes = regexp_bytes_p(mrb, re, self);
  build_ctx c = { mrb, mrb_ary_new(mrb), self };
  picorb_rx_split(re->prog, re->scratch, (const uint8_t *)RSTRING_PTR(self), (size_t)RSTRING_LEN(self), (long)limit, bytes, split_piece, &c);
  regexp_check_exec(mrb, re);
  if (limit == 0) {
    /* trailing empty pieces go, as in CRuby */
    while (RARRAY_LEN(c.out) > 0 && RSTRING_LEN(RARRAY_PTR(c.out)[RARRAY_LEN(c.out) - 1]) == 0) {
      mrb_ary_pop(mrb, c.out);
    }
  }
  return c.out;
}

/* ---- the readings of $~ the compiler emits: $& $1 $` $' $+ ---- */

/* Regexp#names -> the group names in order, each once */
static mrb_value
mrb_regexp_names(mrb_state *mrb, mrb_value self)
{
  picorb_regexp *re = get_regexp(mrb, self);
  int n = (int)re->prog[1] / 2;
  mrb_value ary = mrb_ary_new(mrb);
  for (int g = 1; g < n; g++) {
    size_t len;
    const uint8_t *name = regex_group_name(re->prog, g, &len);
    if (name && picorb_rx_name_is_first(re->prog, g)) {
      mrb_ary_push(mrb, ary, mrb_str_new(mrb, (const char *)name, (mrb_int)len));
    }
  }
  return ary;
}

/* Regexp#named_captures -> {name => [group, ...]} */
static mrb_value
mrb_regexp_named_captures(mrb_state *mrb, mrb_value self)
{
  picorb_regexp *re = get_regexp(mrb, self);
  int n = (int)re->prog[1] / 2;
  mrb_value hash = mrb_hash_new(mrb);
  for (int g = 1; g < n; g++) {
    size_t len;
    const uint8_t *name = regex_group_name(re->prog, g, &len);
    if (!name) continue;
    mrb_value key = mrb_str_new(mrb, (const char *)name, (mrb_int)len);
    mrb_value list = mrb_hash_get(mrb, hash, key);
    if (mrb_nil_p(list)) {
      list = mrb_ary_new(mrb);
      mrb_hash_set(mrb, hash, key, list);
    }
    mrb_ary_push(mrb, list, mrb_int_value(mrb, g));
  }
  return hash;
}

/* MatchData#__group(n) -> String or nil */
static mrb_value
mrb_match_data_group_ref(mrb_state *mrb, mrb_value self)
{
  mrb_int idx;
  mrb_get_args(mrb, "i", &idx);
  picorb_match_data *md = get_match_data(mrb, self);
  if (!md_index(md, &idx)) return mrb_nil_value();
  return md_group(mrb, self, md, idx);
}

/* MatchData#__last_group -> the highest group that took part, or nil */
static mrb_value
mrb_match_data_last_group(mrb_state *mrb, mrb_value self)
{
  picorb_match_data *md = get_match_data(mrb, self);
  for (mrb_int i = md->nsave / 2 - 1; i >= 1; i--) {
    if (md->caps[2 * i] >= 0) return md_group(mrb, self, md, i);
  }
  return mrb_nil_value();
}

/* ---- index, rindex, [], slice, partition, rpartition ---- */

/* The VM's own method, kept under another name at init, takes every
 * pattern that is not a Regexp. */
static mrb_value
fallback(mrb_state *mrb, mrb_value self, mrb_sym name)
{
  const mrb_value *argv;
  mrb_int argc;
  mrb_value blk;
  mrb_get_args(mrb, "*!&", &argv, &argc, &blk);
  return mrb_funcall_with_block(mrb, self, name, argc, argv, blk);
}

/* true and *re when the first argument is a Regexp */
static mrb_bool
regexp_first(mrb_state *mrb, mrb_value *re)
{
  const mrb_value *argv;
  mrb_int argc;
  mrb_get_args(mrb, "*!", &argv, &argc);
  if (argc < 1 || !regexp_p(mrb, argv[0])) return FALSE;
  *re = argv[0];
  return TRUE;
}

/* the offset where the match md over str starts, as md reports offsets */
static mrb_value
match_start(mrb_state *mrb, mrb_value str, mrb_value md)
{
  picorb_match_data *m = get_match_data(mrb, md);
  return md_offset_value(mrb, str, m, m->caps[0]);
}

/* String#index(re, pos = 0) -> offset or nil */
static mrb_value
mrb_string_index(mrb_state *mrb, mrb_value self)
{
  mrb_value re;
  if (!regexp_first(mrb, &re)) return fallback(mrb, self, MRB_SYM(__index_str));
  mrb_value pat;
  mrb_int pos = 0;
  mrb_get_args(mrb, "o|i", &pat, &pos);
  mrb_value md = regexp_match_at(mrb, re, self, pos, TRUE);
  if (mrb_nil_p(md)) return md;
  return match_start(mrb, self, md);
}

/* the last match starting at offset cpos or before (a character offset,
 * or a byte offset for a match by byte): MatchData or nil; $~ follows */
static mrb_value
regexp_rmatch_at(mrb_state *mrb, mrb_value re_obj, mrb_value str, mrb_int cpos)
{
  picorb_regexp *re = get_regexp(mrb, re_obj);
  const uint8_t *s = (const uint8_t *)RSTRING_PTR(str);
  size_t len = (size_t)RSTRING_LEN(str);
  mrb_bool bytes = regexp_bytes_p(mrb, re, str);
  long chars = bytes ? (long)len : picorb_utf8_length(s, len);
  if (cpos < 0) cpos += chars;
  mrb_value md = mrb_nil_value();
  if (cpos >= 0) {
    if (cpos > chars) cpos = chars;
    long b = bytes ? (long)cpos : picorb_utf8_char_to_byte(s, len, (long)cpos);
    int32_t caps[PICORB_RX_MAX_NSAVE];
    mrb_bool hit = picorb_rx_rindex(re->prog, re->scratch, s, len, (size_t)b, bytes, caps);
    regexp_check_exec(mrb, re);
    if (hit) {
      md = match_data_new(mrb, re_obj, str, caps, (int)re->prog[1], bytes, TRUE);
    }
  }
  set_last_match(mrb, md);
  return md;
}

/* String#rindex(re, pos = length) -> character offset or nil */
static mrb_value
mrb_string_rindex(mrb_state *mrb, mrb_value self)
{
  mrb_value re;
  if (!regexp_first(mrb, &re)) return fallback(mrb, self, MRB_SYM(__rindex_str));
  mrb_value pat;
  mrb_int pos = RSTRING_LEN(self);
  mrb_get_args(mrb, "o|i", &pat, &pos);
  mrb_value md = regexp_rmatch_at(mrb, re, self, pos);
  if (mrb_nil_p(md)) return md;
  return match_start(mrb, self, md);
}

/* String#[](re, capture = 0), #slice -> String or nil */
static mrb_value
aref_common(mrb_state *mrb, mrb_value self, mrb_sym fallback_name)
{
  mrb_value re;
  if (!regexp_first(mrb, &re)) return fallback(mrb, self, fallback_name);
  mrb_value pat;
  mrb_value cap = mrb_nil_value();
  mrb_get_args(mrb, "o|o", &pat, &cap);
  mrb_value md = regexp_match_at(mrb, re, self, 0, TRUE);
  if (mrb_nil_p(md)) return md;
  picorb_match_data *m = get_match_data(mrb, md);
  mrb_int idx = 0;
  if (!mrb_nil_p(cap) && !md_resolve(mrb, md, m, cap, &idx)) return mrb_nil_value();
  return md_group(mrb, md, m, idx);
}

static mrb_value
mrb_string_aref(mrb_state *mrb, mrb_value self)
{
  return aref_common(mrb, self, MRB_SYM(__aref_str));
}

static mrb_value
mrb_string_slice(mrb_state *mrb, mrb_value self)
{
  return aref_common(mrb, self, MRB_SYM(__slice_str));
}

/* String#slice!(re, capture = 0) removes the first match, or that group of
 * it, and returns the removed text; nil when nothing matched. Every other
 * form stays with the VM's own slice!. */
static mrb_value
mrb_string_slice_bang(mrb_state *mrb, mrb_value self)
{
  mrb_value re;
  if (!regexp_first(mrb, &re)) return fallback(mrb, self, MRB_SYM(__slice_bang_str));
  mrb_value pat;
  mrb_value cap = mrb_nil_value();
  mrb_get_args(mrb, "o|o", &pat, &cap);
  mrb_check_frozen_value(mrb, self);
  mrb_value md = regexp_match_at(mrb, re, self, 0, TRUE);
  if (mrb_nil_p(md)) return md;
  picorb_match_data *m = get_match_data(mrb, md);
  mrb_int idx = 0;
  if (!mrb_nil_p(cap) && !md_resolve(mrb, md, m, cap, &idx)) return mrb_nil_value();
  int32_t b = m->caps[2 * idx], e = m->caps[2 * idx + 1];
  if (b < 0) return mrb_nil_value();
  mrb_value removed = str_piece(mrb, self, b, e - b);
  mrb_value rest = str_piece(mrb, self, 0, b);
  mrb_str_cat(mrb, rest, RSTRING_PTR(self) + e, RSTRING_LEN(self) - e);
  mrb_funcall_argv(mrb, self, MRB_SYM(replace), 1, &rest);
  return removed;
}

/* str[re] = value and str[re, group] = value: value takes the place of the
 * first match, or of that group of it */
static mrb_value
mrb_string_aset(mrb_state *mrb, mrb_value self)
{
  mrb_value re;
  if (!regexp_first(mrb, &re)) return fallback(mrb, self, MRB_SYM(__aset_str));
  mrb_value pat, cap, val;
  mrb_int argc = mrb_get_args(mrb, "oo|o", &pat, &cap, &val);
  if (argc == 2) {
    val = cap;
    cap = mrb_fixnum_value(0);
  }
  mrb_value md = regexp_match_at(mrb, re, self, 0, TRUE);
  if (mrb_nil_p(md)) mrb_raise(mrb, E_INDEX_ERROR, "regexp not matched");
  picorb_match_data *m = get_match_data(mrb, md);
  mrb_int idx;
  /* a negative number reaches the groups only, not the whole match */
  if (!md_resolve(mrb, md, m, cap, &idx) ||
      (idx == 0 && !mrb_symbol_p(cap) && !mrb_string_p(cap) && mrb_as_int(mrb, cap) < 0)) mrb_raisef(mrb, E_INDEX_ERROR, "index %v out of regexp", cap);
  int32_t b = m->caps[2 * idx], e = m->caps[2 * idx + 1];
  if (b < 0) mrb_raisef(mrb, E_INDEX_ERROR, "regexp group %i not matched", idx);
  mrb_ensure_string_type(mrb, val);
  mrb_check_frozen_value(mrb, self);
  mrb_value out = mrb_str_new(mrb, RSTRING_PTR(self), b);
  mrb_str_cat(mrb, out, RSTRING_PTR(val), RSTRING_LEN(val));
  mrb_str_cat(mrb, out, RSTRING_PTR(self) + e, RSTRING_LEN(self) - e);
  /* the encoding of self, unless value alone has bytes past 0x7F; with them
   * in both and one binary, which CRuby refuses, binary */
  mrb_bool self_binary = RSTR_BINARY_P(mrb_str_ptr(self));
  mrb_bool val_binary = RSTR_BINARY_P(mrb_str_ptr(val));
  mrb_bool binary = self_binary;
  if (self_binary != val_binary && str_has_high(val)) binary = val_binary || str_has_high(self);
  if (binary) RSTR_ENCODING_SET(mrb_str_ptr(out), MRB_STR_ENCODING_BINARY);
  mrb_funcall_argv(mrb, self, MRB_SYM(replace), 1, &out);
  return val;
}

/* [before, match, after] for the match at bytes b..e, or the no-match
 * triple [str, "", ""] (["", "", str] from the right) */
static mrb_value
partition_result(mrb_state *mrb, mrb_value str, mrb_int b, mrb_int e, mrb_bool from_right)
{
  mrb_value parts[3];
  if (b < 0) {
    parts[0] = from_right ? str_piece(mrb, str, 0, 0) : mrb_str_dup(mrb, str);
    parts[1] = str_piece(mrb, str, 0, 0);
    parts[2] = from_right ? mrb_str_dup(mrb, str) : str_piece(mrb, str, 0, 0);
  } else {
    parts[0] = str_piece(mrb, str, 0, b);
    parts[1] = str_piece(mrb, str, b, e - b);
    parts[2] = str_piece(mrb, str, e, RSTRING_LEN(str) - e);
  }
  return mrb_ary_new_from_values(mrb, 3, parts);
}

/* the last occurrence of needle in str as a byte offset, or -1 */
static mrb_int
rindex_bytes(mrb_value str, mrb_value needle)
{
  mrb_int nlen = RSTRING_LEN(needle);
  for (mrb_int b = RSTRING_LEN(str) - nlen; b >= 0; b--) {
    if (memcmp(RSTRING_PTR(str) + b, RSTRING_PTR(needle), (size_t)nlen) == 0) return b;
  }
  return -1;
}

/* String#partition(pattern), #rpartition(pattern), for a Regexp or a
 * String. Both are implemented here in full: mruby has them only with
 * mruby-string-ext, which a build may leave out. */
static mrb_value
partition_common(mrb_state *mrb, mrb_value self, mrb_bool from_right)
{
  mrb_value pat;
  mrb_get_args(mrb, "o", &pat);
  mrb_int b = -1, e = -1;
  if (regexp_p(mrb, pat)) {
    mrb_value md = from_right ? regexp_rmatch_at(mrb, pat, self, RSTRING_LEN(self))
                              : regexp_match_at(mrb, pat, self, 0, TRUE);
    if (!mrb_nil_p(md)) {
      picorb_match_data *m = get_match_data(mrb, md);
      b = m->caps[0];
      e = m->caps[1];
    }
  } else {
    mrb_ensure_string_type(mrb, pat);
    b = from_right ? rindex_bytes(self, pat)
                   : mrb_str_index(mrb, self, RSTRING_PTR(pat), RSTRING_LEN(pat), 0);
    if (b >= 0) e = b + RSTRING_LEN(pat);
  }
  return partition_result(mrb, self, b, e, from_right);
}

static mrb_value
mrb_string_partition(mrb_state *mrb, mrb_value self)
{
  return partition_common(mrb, self, FALSE);
}

static mrb_value
mrb_string_rpartition(mrb_state *mrb, mrb_value self)
{
  return partition_common(mrb, self, TRUE);
}

/* keep the VM's method under alias_name when it exists */
static void
keep_original(mrb_state *mrb, struct RClass *c, mrb_sym alias_name, mrb_sym name)
{
  struct RClass *found = c;
  mrb_method_t m = mrb_method_search_vm(mrb, &found, name);
  if (MRB_METHOD_UNDEF_P(m)) return;
  mrb_alias_method(mrb, c, alias_name, name);
}

/* ---- init ---- */

void
mrb_picoruby_regexp_gem_init(mrb_state *mrb)
{
  class_Regexp = mrb_define_class_id(mrb, MRB_SYM(Regexp), mrb->object_class);
  MRB_SET_INSTANCE_TT(class_Regexp, MRB_TT_DATA);
  mrb_undef_class_method_id(mrb, class_Regexp, MRB_SYM(allocate));

  mrb_define_class_method_id(mrb, class_Regexp, MRB_SYM(compile), mrb_regexp_s_compile, MRB_ARGS_ARG(1, 2));
  mrb_define_class_method_id(mrb, class_Regexp, MRB_SYM(new), mrb_regexp_s_new, MRB_ARGS_ARG(1, 2));
  mrb_define_class_method_id(mrb, class_Regexp, MRB_SYM(__cache_size), mrb_regexp_s_cache_size, MRB_ARGS_NONE());
  mrb_define_class_method_id(mrb, class_Regexp, MRB_SYM(__cache_max_bytes), mrb_regexp_s_cache_max_bytes, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Regexp, MRB_SYM(__footprint), mrb_regexp_footprint, MRB_ARGS_NONE());
#if PICORB_REGEXP_CACHE_SIZE > 0
  rx_index = kh_init(rx_cache, mrb);
  rx_slots = mrb_ary_new_capa(mrb, PICORB_REGEXP_CACHE_SIZE);
  mrb_ary_set(mrb, rx_slots, PICORB_REGEXP_CACHE_SIZE - 1, mrb_nil_value());
  mrb_gc_register(mrb, rx_slots);
  rx_next = 0;
#endif
  mrb_define_class_method_id(mrb, class_Regexp, MRB_SYM(last_match), mrb_regexp_s_last_match, MRB_ARGS_OPT(1));

  /* $~ is a global name whose value belongs to the method scope: the
   * engine publishes into the scope's slot, and the name reads it */
  mrb_gv_define_virtual(mrb, mrb_intern_lit(mrb, "$~"), backref_gv_get, backref_gv_set);

  mrb_define_private_method_id(mrb, class_Regexp, MRB_SYM(initialize_copy), mrb_regexp_init_copy, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, class_Regexp, MRB_SYM(match), mrb_regexp_match, MRB_ARGS_ARG(1, 1)|MRB_ARGS_BLOCK());
  mrb_define_method_id(mrb, class_Regexp, MRB_SYM_Q(match), mrb_regexp_match_p, MRB_ARGS_ARG(1, 1));
  mrb_define_method_id(mrb, class_Regexp, mrb_intern_lit(mrb, "==="), mrb_regexp_eqq, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, class_Regexp, mrb_intern_lit(mrb, "=~"), mrb_regexp_match_op, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, class_Regexp, MRB_SYM(source), mrb_regexp_source, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Regexp, MRB_SYM(to_s), mrb_regexp_to_s, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Regexp, MRB_SYM(inspect), mrb_regexp_inspect, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Regexp, MRB_SYM_Q(casefold), mrb_regexp_casefold_p, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Regexp, MRB_SYM(options), mrb_regexp_options, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Regexp, MRB_SYM(names), mrb_regexp_names, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Regexp, MRB_SYM(named_captures), mrb_regexp_named_captures, MRB_ARGS_NONE());

  class_MatchData = mrb_define_class_id(mrb, MRB_SYM(MatchData), mrb->object_class);
  MRB_SET_INSTANCE_TT(class_MatchData, MRB_TT_DATA);
  mrb_undef_class_method_id(mrb, class_MatchData, MRB_SYM(new));

  mrb_define_private_method_id(mrb, class_MatchData, MRB_SYM(initialize_copy), mrb_match_data_init_copy, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, class_MatchData, MRB_OPSYM(aref), mrb_match_data_aref, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, class_MatchData, MRB_SYM(to_a), mrb_match_data_to_a, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_MatchData, MRB_SYM(captures), mrb_match_data_captures, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_MatchData, MRB_SYM(length), mrb_match_data_length, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_MatchData, MRB_SYM(size), mrb_match_data_length, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_MatchData, MRB_SYM(string), mrb_match_data_string, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_MatchData, MRB_SYM(regexp), mrb_match_data_regexp, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_MatchData, MRB_SYM(pre_match), mrb_match_data_pre_match, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_MatchData, MRB_SYM(post_match), mrb_match_data_post_match, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_MatchData, MRB_SYM(begin), mrb_match_data_begin, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, class_MatchData, MRB_SYM(end), mrb_match_data_end, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, class_MatchData, MRB_SYM(offset), mrb_match_data_offset, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, class_MatchData, MRB_SYM(to_s), mrb_match_data_to_s, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_MatchData, MRB_SYM(inspect), mrb_match_data_inspect, MRB_ARGS_NONE());

  struct RClass *string_class = mrb->string_class;
  struct RClass *enumerable = mrb_module_get_id(mrb, MRB_SYM(Enumerable));
  mrb_define_alias_id(mrb, enumerable, MRB_SYM(__grep), MRB_SYM(grep));
  mrb_define_method_id(mrb, enumerable, MRB_SYM(grep), mrb_enum_grep, MRB_ARGS_REQ(1)|MRB_ARGS_BLOCK());

  mrb_define_method_id(mrb, string_class, MRB_SYM(match), mrb_string_match, MRB_ARGS_ARG(1, 1)|MRB_ARGS_BLOCK());
  mrb_define_method_id(mrb, string_class, MRB_SYM_Q(match), mrb_string_match_p, MRB_ARGS_ARG(1, 1));
  mrb_define_method_id(mrb, string_class, mrb_intern_lit(mrb, "=~"), mrb_string_match_op, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, string_class, MRB_SYM(sub), mrb_string_sub, MRB_ARGS_ARG(1, 1) | MRB_ARGS_BLOCK());
  mrb_define_method_id(mrb, string_class, MRB_SYM(gsub), mrb_string_gsub, MRB_ARGS_ARG(1, 1) | MRB_ARGS_BLOCK());
  mrb_define_method_id(mrb, string_class, MRB_SYM_B(sub), mrb_string_sub_bang, MRB_ARGS_ARG(1, 1) | MRB_ARGS_BLOCK());
  mrb_define_method_id(mrb, string_class, MRB_SYM_B(gsub), mrb_string_gsub_bang, MRB_ARGS_ARG(1, 1) | MRB_ARGS_BLOCK());
  mrb_define_method_id(mrb, string_class, MRB_SYM(scan), mrb_string_scan, MRB_ARGS_REQ(1) | MRB_ARGS_BLOCK());
  mrb_define_method_id(mrb, string_class, MRB_SYM_Q(start_with), mrb_string_start_with, MRB_ARGS_ANY());

  struct RClass *symbol_class = mrb->symbol_class;
  mrb_define_method_id(mrb, symbol_class, mrb_intern_lit(mrb, "=~"), mrb_symbol_match_op, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, symbol_class, MRB_SYM(match), mrb_symbol_match, MRB_ARGS_ARG(1, 1)|MRB_ARGS_BLOCK());
  mrb_define_method_id(mrb, symbol_class, MRB_SYM_Q(match), mrb_symbol_match_p, MRB_ARGS_ARG(1, 1));

  /* the C side of mrblib/regexp.rb */
  mrb_define_class_method_id(mrb, class_Regexp, MRB_SYM(escape), mrb_regexp_escape, MRB_ARGS_REQ(1));
  mrb_define_class_method_id(mrb, class_Regexp, MRB_SYM(quote), mrb_regexp_escape, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, class_Regexp, MRB_SYM(__bmatch), mrb_regexp_bmatch, MRB_ARGS_REQ(2));
  mrb_define_method_id(mrb, class_Regexp, MRB_SYM(__smatch), mrb_regexp_smatch, MRB_ARGS_REQ(4));
  mrb_define_method_id(mrb, class_Regexp, MRB_SYM_Q(__bytes), mrb_regexp_bytes_p, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_MatchData, MRB_SYM_Q(__bytes), mrb_match_data_bytes_p, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_MatchData, MRB_SYM_Q(__literal), mrb_match_data_literal_p, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, string_class, MRB_SYM_Q(__binary), mrb_string_binary_p, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Regexp, MRB_SYM_Q(__has_high), mrb_regexp_has_high_p, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, string_class, MRB_SYM_Q(__has_high), mrb_string_has_high_p, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_MatchData, MRB_SYM(byteoffset), mrb_match_data_byteoffset, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, string_class, MRB_SYM(__sub), mrb_string_sub_c, MRB_ARGS_REQ(3));
  mrb_define_method_id(mrb, string_class, MRB_SYM(__scan), mrb_string_scan_c, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, string_class, MRB_SYM(__split), mrb_string_split_c, MRB_ARGS_REQ(2));

  /* $& $1 $` $' $+ read $~ through these */
  mrb_define_method_id(mrb, class_MatchData, MRB_SYM(__group), mrb_match_data_group_ref, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, class_MatchData, MRB_SYM(__pre_match), mrb_match_data_pre_match, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_MatchData, MRB_SYM(__post_match), mrb_match_data_post_match, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_MatchData, MRB_SYM(__last_group), mrb_match_data_last_group, MRB_ARGS_NONE());

  /* index, rindex, [], []=, slice, slice!, partition and rpartition take a
   * Regexp; the VM's own versions stay behind for every other pattern */
  keep_original(mrb, string_class, MRB_SYM(__index_str), MRB_SYM(index));
  keep_original(mrb, string_class, MRB_SYM(__rindex_str), MRB_SYM(rindex));
  keep_original(mrb, string_class, MRB_SYM(__aref_str), MRB_OPSYM(aref));
  keep_original(mrb, string_class, MRB_SYM(__aset_str), MRB_OPSYM(aset));
  keep_original(mrb, string_class, MRB_SYM(__slice_str), MRB_SYM(slice));
  keep_original(mrb, string_class, MRB_SYM(__slice_bang_str), MRB_SYM_B(slice));
  mrb_define_method_id(mrb, string_class, MRB_SYM(index), mrb_string_index, MRB_ARGS_ARG(1, 1));
  mrb_define_method_id(mrb, string_class, MRB_SYM(rindex), mrb_string_rindex, MRB_ARGS_ARG(1, 1));
  mrb_define_method_id(mrb, string_class, MRB_OPSYM(aref), mrb_string_aref, MRB_ARGS_ARG(1, 1));
  mrb_define_method_id(mrb, string_class, MRB_OPSYM(aset), mrb_string_aset, MRB_ARGS_ARG(2, 1));
  mrb_define_method_id(mrb, string_class, MRB_SYM(slice), mrb_string_slice, MRB_ARGS_ARG(1, 1));
  mrb_define_method_id(mrb, string_class, MRB_SYM_B(slice), mrb_string_slice_bang, MRB_ARGS_ARG(1, 1));
  mrb_define_method_id(mrb, string_class, MRB_SYM(partition), mrb_string_partition, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, string_class, MRB_SYM(rpartition), mrb_string_rpartition, MRB_ARGS_REQ(1));
}

void
mrb_picoruby_regexp_gem_final(mrb_state *mrb)
{
#if PICORB_REGEXP_CACHE_SIZE > 0
  if (rx_index) kh_destroy(rx_cache, mrb, rx_index);
  rx_index = NULL;
#endif
}
