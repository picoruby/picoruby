#include <mrubyc.h>

#include <string.h>
#include <stdio.h>

/*
 * Regexp: instance->data holds picorb_regexp: the compiled program,
 * a scratch block for the VM sized once at compile time (so a match
 * on the Pike VM allocates nothing; the backtracker of a pattern with
 * a backreference does), the option bits and the pattern text (a String,
 * ref-counted). The destructor frees the program and the scratch and
 * releases the text.
 *
 * MatchData: instance->data holds picorb_match_data, a variable-size
 * struct with the frozen subject and the Regexp (both ref-counted)
 * and the capture positions as byte offsets.
 */

typedef struct {
  uint32_t *prog;
  uint32_t *scratch;
  int options;
  mrbc_value source;
} picorb_regexp;

typedef struct {
  int nsave;
  int bytes;           /* the match ran by byte: offsets are reported as bytes */
  mrbc_value str;
  mrbc_value regexp;
  int32_t caps[];
} picorb_match_data;

static mrbc_class *class_Regexp;
static mrbc_class *class_MatchData;
static mrbc_class *class_RegexpError;

/* The engine's compiler and its backtracker allocate through these
 * names; mruby/c's allocator has no VM argument. The Pike VM allocates
 * nothing. */
void *
regex_malloc(size_t n)
{
  return mrbc_raw_alloc((unsigned int)n);
}

void *
regex_realloc(void *p, size_t n)
{
  return mrbc_raw_realloc(p, (unsigned int)n);
}

void
regex_free(void *p)
{
  mrbc_raw_free(p);
}

static void
regexp_destructor(mrbc_value *self)
{
  picorb_regexp *re = (picorb_regexp *)self->instance->data;
  mrbc_raw_free(re->prog);
  mrbc_raw_free(re->scratch);
  re->prog = NULL;
  re->scratch = NULL;
  mrbc_decref(&re->source);
}

static void
match_data_destructor(mrbc_value *self)
{
  picorb_match_data *md = (picorb_match_data *)self->instance->data;
  mrbc_decref(&md->str);
  mrbc_decref(&md->regexp);
}

static int
regexp_p(const mrbc_value *v)
{
  return v->tt == MRBC_TT_OBJECT && v->instance->cls == class_Regexp;
}

static picorb_regexp *
get_regexp(const mrbc_value *v)
{
  return (picorb_regexp *)v->instance->data;
}

static picorb_match_data *
get_match_data(const mrbc_value *v)
{
  return (picorb_match_data *)v->instance->data;
}

/* ---- Regexp ---- */

/* A new Regexp, or nil after raising. bytes compiles the pattern by byte
 * besides what options say (mruby/c has no binary Strings, so only a
 * copy of a byte regexp asks for it). */
static mrbc_value
regexp_new(mrbc_vm *vm, const char *src, int slen, int options, int bytes)
{
  size_t nwords;
  const char *err;
  size_t err_at;

  int flags = picorb_rx_engine_flags(options);
  if (bytes) flags |= (int)REGEX_BYTES;
  uint32_t *prog = regex_compile_words((const uint8_t *)src, (size_t)slen, flags,
                                          &nwords, &err, &err_at);
  if (!prog) {
    mrbc_raisef(vm, class_RegexpError, "%s at byte %d: /%s/", err, (int)err_at, src);
    return mrbc_nil_value();
  }
  uint32_t *scratch = mrbc_raw_alloc((unsigned int)(sizeof(uint32_t) * regex_scratch_words(prog)));
  if (!scratch) {
    mrbc_raw_free(prog);
    mrbc_raise(vm, MRBC_CLASS(NoMemoryError), "regexp scratch");
    return mrbc_nil_value();
  }
  mrbc_value obj = mrbc_instance_new(vm, class_Regexp, sizeof(picorb_regexp));
  if (obj.tt != MRBC_TT_OBJECT) {
    mrbc_raw_free(prog);
    mrbc_raw_free(scratch);
    mrbc_raise(vm, MRBC_CLASS(NoMemoryError), "regexp object");
    return mrbc_nil_value();
  }
  picorb_regexp *re = get_regexp(&obj);
  scratch[0] = 0;   /* no search yet, no error (regex_exec_error) */
  re->prog = prog;
  re->scratch = scratch;
  re->options = options;
  re->source = mrbc_string_new(vm, src, slen);
  return obj;
}

/* the options an argument of Regexp.compile stands for; -1 after raising */
static int
options_from_arg(mrbc_vm *vm, const mrbc_value *flags)
{
  switch (flags->tt) {
  case MRBC_TT_NIL:
  case MRBC_TT_FALSE:
    return 0;
  case MRBC_TT_STRING: {
    int options = picorb_rx_options_from_letters(mrbc_string_cstr(flags), (size_t)mrbc_string_size(flags));
    if (options < 0) {
      mrbc_raise(vm, MRBC_CLASS(ArgumentError), "unknown regexp option");
      return -1;
    }
    return options;
  }
  case MRBC_TT_INTEGER:
    return (int)(flags->i & PICORB_RX_ALL);
  default:
    /* any other truthy value means IGNORECASE, as in CRuby */
    return PICORB_RX_IGNORECASE;
  }
}

/* Regexp.compile(pattern, options = nil, encoding = nil), Regexp.new */
static void
c_regexp_compile(mrbc_vm *vm, mrbc_value v[], int argc)
{
  if (argc < 1) {
    mrbc_raise(vm, MRBC_CLASS(ArgumentError), "wrong number of arguments");
    return;
  }
  if (regexp_p(&v[1])) {
    picorb_regexp *re = get_regexp(&v[1]);
    mrbc_value obj = regexp_new(vm, mrbc_string_cstr(&re->source), mrbc_string_size(&re->source), re->options,
                                (regex_prog_flags(re->prog) & (int)REGEX_BYTES) != 0);
    SET_RETURN(obj);
    return;
  }
  if (v[1].tt != MRBC_TT_STRING) {
    mrbc_raise(vm, MRBC_CLASS(TypeError), "no implicit conversion into String");
    return;
  }
  int options = 0;
  if (argc >= 2) {
    options = options_from_arg(vm, &v[2]);
    if (options < 0) return;
  }
  mrbc_value obj = regexp_new(vm, mrbc_string_cstr(&v[1]), mrbc_string_size(&v[1]), options, 0);
  SET_RETURN(obj);
}

/* Regexp#dup: Object#dup of mruby/c makes the copy with no data area,
 * and then the destructor frees what lies past it. The copy compiles
 * the source again, as Regexp.new(regexp) does. */
static void
c_regexp_dup(mrbc_vm *vm, mrbc_value v[], int argc)
{
  picorb_regexp *re = get_regexp(&v[0]);
  mrbc_value obj = regexp_new(vm, mrbc_string_cstr(&re->source), mrbc_string_size(&re->source), re->options,
                              (regex_prog_flags(re->prog) & (int)REGEX_BYTES) != 0);
  SET_RETURN(obj);
}

/* A search that could not give the right answer is an error, not a
 * miss (regex_exec_error): raised, and true, so that the caller
 * returns at once */
static int
regexp_exec_failed(mrbc_vm *vm, picorb_regexp *re)
{
  const char *e = regex_exec_error(re->prog, re->scratch);
  if (!e) return 0;
  mrbc_raise(vm, class_RegexpError, e);
  return 1;
}

/* Encoding::CompatibilityError where the build has Encoding, defined
 * under it here when the build has not (Encoding comes from a gem
 * initialized after this one); ArgumentError in a build without Encoding */
static void
raise_incompatible(mrbc_vm *vm, int mode)
{
  mrbc_class *c = MRBC_CLASS(ArgumentError);
  mrbc_class *enc = mrbc_get_class_by_name("Encoding");
  if (enc) {
    mrbc_value *k = mrbc_get_class_const(enc, mrbc_str_to_symid("CompatibilityError"));
    if (k && k->tt == MRBC_TT_CLASS) {
      c = k->cls;
    }
    else {
      mrbc_class *super = mrbc_get_class_by_name("EncodingError");
      if (!super) super = MRBC_CLASS(StandardError);
      c = mrbc_define_class_under(vm, enc, "CompatibilityError", super);
    }
  }
  mrbc_raise(vm, c, picorb_rx_mode_error(mode));
}

/* 1 when a match of re over str runs by byte, 0 when by character, -1
 * after raising for a pairing picorb_rx_mode refuses. mruby/c has no
 * binary Strings: a subject is never binary here. */
static int
regexp_bytes_p(mrbc_vm *vm, picorb_regexp *re, const mrbc_value *str)
{
  int flags = regex_prog_flags(re->prog);
  /* the subject's bytes matter only for a byte pattern with a unit past
   * 0x7F (no subject is binary here); a UTF-8 regexp never scans */
  bool high = false;
  if ((flags & (int)REGEX_HAS_HIGH) && (flags & (int)REGEX_BYTES)) {
    high = picorb_rx_has_high((const uint8_t *)mrbc_string_cstr(str), (size_t)mrbc_string_size(str));
  }
  int mode = picorb_rx_mode(flags, false, high);
  if (mode < 0) { raise_incompatible(vm, mode); return -1; }
  return mode == PICORB_RX_BYTES;
}

/* Run re over str from position cpos, a character offset when the match
 * runs by character and a byte offset when by byte (*bytes, when given,
 * says which). caps gets the byte offsets. 0 when cpos is outside the
 * string, nothing matches, or the pairing was refused (raised). */
static int
regexp_run(mrbc_vm *vm, picorb_regexp *re, const mrbc_value *str, mrbc_int_t cpos, int32_t *caps, int first_only, int *bytes)
{
  const uint8_t *s = (const uint8_t *)mrbc_string_cstr(str);
  size_t len = (size_t)mrbc_string_size(str);
  int by = regexp_bytes_p(vm, re, str);
  if (by < 0) return 0;
  if (bytes) *bytes = by;
  long b;
  if (by) {
    if (cpos < 0) cpos += (mrbc_int_t)len;
    if (cpos < 0 || (size_t)cpos > len) return 0;
    b = (long)cpos;
  }
  else {
    if (cpos < 0) {
      cpos += picorb_utf8_length(s, len);
      if (cpos < 0) return 0;
    }
    b = picorb_utf8_char_to_byte(s, len, (long)cpos);
    if (b < 0) return 0;
  }
  int hit = regex_exec(re->prog, s, len, (size_t)b, caps, first_only != 0, by != 0, re->scratch);
  if (!hit) regexp_exec_failed(vm, re);
  return hit;
}

static mrbc_value
match_data_new(mrbc_vm *vm, mrbc_value *re_obj, const mrbc_value *str, const int32_t *caps, int nsave, int bytes)
{
  int size = (int)(sizeof(picorb_match_data) + sizeof(int32_t) * (size_t)nsave);
  mrbc_value obj = mrbc_instance_new(vm, class_MatchData, size);
  if (obj.tt != MRBC_TT_OBJECT) {
    mrbc_raise(vm, MRBC_CLASS(NoMemoryError), "match data");
    return mrbc_nil_value();
  }
  picorb_match_data *md = get_match_data(&obj);
  md->nsave = nsave;
  md->bytes = bytes;
  md->str = mrbc_string_new(vm, mrbc_string_cstr(str), mrbc_string_size(str));
  md->regexp = *re_obj;
  mrbc_incref(&md->regexp);
  memcpy(md->caps, caps, sizeof(int32_t) * (size_t)nsave);
  return obj;
}

/* MatchData#dup: Object#dup of mruby/c makes the copy with no data
 * area. The copy gets the positions, the subject and the Regexp of the
 * original, as match_data_new gives them. */
static void
c_match_data_dup(mrbc_vm *vm, mrbc_value v[], int argc)
{
  picorb_match_data *md = get_match_data(&v[0]);
  mrbc_value obj = match_data_new(vm, &md->regexp, &md->str, md->caps, md->nsave, md->bytes);
  SET_RETURN(obj);
}

/* $~: one global, not per frame as in CRuby. The compiler reads $&,
 * $1, $` and $' through it (MatchData#__group and friends below).
 * The global takes over the reference passed in. */
static void
set_last_match(mrbc_value md)
{
  static mrbc_sym sym = 0;
  if (!sym) sym = mrbc_str_to_symid("$~");
  mrbc_set_global(sym, &md);
}

/* the whole match: MatchData or nil, and $~ follows */
static mrbc_value
regexp_match_at(mrbc_vm *vm, mrbc_value *re_obj, const mrbc_value *str, mrbc_int_t cpos)
{
  picorb_regexp *re = get_regexp(re_obj);
  int32_t caps[PICORB_RX_MAX_NSAVE];
  int bytes = 0;
  if (!regexp_run(vm, re, str, cpos, caps, 0, &bytes)) {
    set_last_match(mrbc_nil_value());
    return mrbc_nil_value();
  }
  mrbc_value md = match_data_new(vm, re_obj, str, caps, (int)re->prog[1], bytes);
  if (md.tt == MRBC_TT_OBJECT) {
    mrbc_incref(&md);
    set_last_match(md);
  }
  return md;
}

/* yes or no, without capture positions */
static int
regexp_test_at(mrbc_vm *vm, const mrbc_value *re_obj, const mrbc_value *str, mrbc_int_t cpos)
{
  int32_t caps[PICORB_RX_MAX_NSAVE];
  return regexp_run(vm, get_regexp(re_obj), str, cpos, caps, 1, NULL);
}

/* the offset (character, or byte for a match by byte) of byte offset
 * boff in the subject of md */
static mrbc_int_t
md_char_offset(picorb_match_data *md, int32_t boff)
{
  if (md->bytes) return (mrbc_int_t)boff;
  return (mrbc_int_t)picorb_utf8_byte_to_char((const uint8_t *)mrbc_string_cstr(&md->str),
                                              (size_t)mrbc_string_size(&md->str), boff);
}

/* the offset where the match starts, or -1; $~ follows */
static long
regexp_index_of(mrbc_vm *vm, mrbc_value *re_obj, const mrbc_value *str)
{
  mrbc_value md = regexp_match_at(vm, re_obj, str, 0);
  if (md.tt != MRBC_TT_OBJECT) return -1;
  picorb_match_data *m = get_match_data(&md);
  long c = (long)md_char_offset(m, m->caps[0]);
  mrbc_decref(&md);
  return c;
}

/* the pos argument of match and match?: v[2] when given, else 0 */
static int
pos_arg(mrbc_vm *vm, mrbc_value v[], int argc, mrbc_int_t *pos)
{
  *pos = 0;
  if (argc < 2) return 1;
  if (v[2].tt != MRBC_TT_INTEGER) {
    mrbc_raise(vm, MRBC_CLASS(TypeError), "no implicit conversion into Integer");
    return 0;
  }
  *pos = v[2].i;
  return 1;
}

/* The subject of a match: the String itself, or a Symbol as the
 * String of its name, which the caller releases with subject_release.
 * Raises and returns false on anything else. */
static bool
subject_of(mrbc_vm *vm, const mrbc_value *arg, mrbc_value *subj)
{
  if (arg->tt == MRBC_TT_STRING) { *subj = *arg; return true; }
  if (arg->tt == MRBC_TT_SYMBOL) {
    *subj = mrbc_string_new_cstr(vm, mrbc_symbol_cstr(arg));
    return true;
  }
  mrbc_raise(vm, MRBC_CLASS(TypeError), "no implicit conversion into String");
  return false;
}

static void
subject_release(const mrbc_value *arg, mrbc_value *subj)
{
  if (arg->tt == MRBC_TT_SYMBOL) mrbc_decref(subj);
}

/* Regexp#match(str, pos = 0) -> MatchData or nil */
static void
c_regexp_match(mrbc_vm *vm, mrbc_value v[], int argc)
{
  mrbc_int_t pos;
  mrbc_value subj;
  if (argc < 1 || v[1].tt == MRBC_TT_NIL) { SET_NIL_RETURN(); return; }
  if (!subject_of(vm, &v[1], &subj)) return;
  if (!pos_arg(vm, v, argc, &pos)) { subject_release(&v[1], &subj); return; }
  mrbc_value md = regexp_match_at(vm, &v[0], &subj, pos);
  subject_release(&v[1], &subj);
  SET_RETURN(md);
}

/* Regexp#match?(str, pos = 0) -> true or false */
static void
c_regexp_match_p(mrbc_vm *vm, mrbc_value v[], int argc)
{
  mrbc_int_t pos;
  mrbc_value subj;
  if (argc < 1 || v[1].tt == MRBC_TT_NIL) { SET_FALSE_RETURN(); return; }
  if (!subject_of(vm, &v[1], &subj)) return;
  if (!pos_arg(vm, v, argc, &pos)) { subject_release(&v[1], &subj); return; }
  bool hit = regexp_test_at(vm, &v[0], &subj, pos);
  subject_release(&v[1], &subj);
  if (hit) SET_TRUE_RETURN(); else SET_FALSE_RETURN();
}

/* Regexp#===(obj) -> true or false; a non-String is false */
static void
c_regexp_eqq(mrbc_vm *vm, mrbc_value v[], int argc)
{
  if (argc < 1) { SET_FALSE_RETURN(); return; }
  if (v[1].tt == MRBC_TT_SYMBOL) {
    mrbc_value s = mrbc_string_new_cstr(vm, mrbc_symbol_cstr(&v[1]));
    long c = regexp_index_of(vm, &v[0], &s);
    mrbc_decref(&s);
    if (c >= 0) SET_TRUE_RETURN(); else SET_FALSE_RETURN();
    return;
  }
  if (v[1].tt != MRBC_TT_STRING) { SET_FALSE_RETURN(); return; }
  if (regexp_index_of(vm, &v[0], &v[1]) >= 0) SET_TRUE_RETURN(); else SET_FALSE_RETURN();
}

/* Regexp#=~(str) -> Integer or nil */
static void
c_regexp_match_op(mrbc_vm *vm, mrbc_value v[], int argc)
{
  mrbc_value subj;
  if (argc < 1 || v[1].tt == MRBC_TT_NIL) { SET_NIL_RETURN(); return; }
  if (!subject_of(vm, &v[1], &subj)) return;
  long c = regexp_index_of(vm, &v[0], &subj);
  subject_release(&v[1], &subj);
  if (c < 0) SET_NIL_RETURN(); else SET_INT_RETURN((mrbc_int_t)c);
}

/* Regexp#source -> String */
static void
c_regexp_source(mrbc_vm *vm, mrbc_value v[], int argc)
{
  picorb_regexp *re = get_regexp(&v[0]);
  mrbc_incref(&re->source);
  SET_RETURN(re->source);
}

/* Regexp#to_s -> "(?mix-:source)" */
static void
c_regexp_to_s(mrbc_vm *vm, mrbc_value v[], int argc)
{
  picorb_regexp *re = get_regexp(&v[0]);
  char prefix[8];
  int n = picorb_rx_to_s_prefix(re->options, prefix);
  mrbc_value result = mrbc_string_new(vm, prefix, n);
  mrbc_string_append(&result, &re->source);
  mrbc_string_append_cstr(&result, ")");
  SET_RETURN(result);
}

/* Regexp#inspect -> "/source/mixn" */
static void
c_regexp_inspect(mrbc_vm *vm, mrbc_value v[], int argc)
{
  picorb_regexp *re = get_regexp(&v[0]);
  char letters[5];
  picorb_rx_letters(re->options, letters);
  mrbc_value result = mrbc_string_new_cstr(vm, "/");
  mrbc_string_append(&result, &re->source);
  mrbc_string_append_cstr(&result, "/");
  mrbc_string_append_cstr(&result, letters);
  SET_RETURN(result);
}

/* Regexp#casefold? -> true or false */
static void
c_regexp_casefold_p(mrbc_vm *vm, mrbc_value v[], int argc)
{
  picorb_regexp *re = get_regexp(&v[0]);
  if (re->options & PICORB_RX_IGNORECASE) SET_TRUE_RETURN(); else SET_FALSE_RETURN();
}

/* Regexp#options -> Integer */
static void
c_regexp_options(mrbc_vm *vm, mrbc_value v[], int argc)
{
  picorb_regexp *re = get_regexp(&v[0]);
  SET_INT_RETURN(re->options);
}

/* ---- MatchData ---- */

/* the text of group idx, or nil when the group did not take part */
static mrbc_value
md_group(mrbc_vm *vm, picorb_match_data *md, int idx)
{
  int32_t b = md->caps[2 * idx], e = md->caps[2 * idx + 1];
  if (b < 0) return mrbc_nil_value();
  return mrbc_string_new(vm, mrbc_string_cstr(&md->str) + b, e - b);
}

/* the group an argument stands for: an Integer index (negative
 * counts from the end) or a String or Symbol group name. 0 when an
 * index is out of range, with IndexError raised on a name the pattern
 * does not have and TypeError on anything else. */
static int
md_resolve(mrbc_vm *vm, picorb_match_data *md, const mrbc_value *arg, mrbc_int_t *idx)
{
  const char *name = NULL;
  size_t nlen = 0;
  if (arg->tt == MRBC_TT_SYMBOL) {
    name = mrbc_symbol_cstr(arg);
    nlen = strlen(name);
  } else if (arg->tt == MRBC_TT_STRING) {
    name = mrbc_string_cstr(arg);
    nlen = (size_t)mrbc_string_size(arg);
  } else if (arg->tt != MRBC_TT_INTEGER) {
    mrbc_raise(vm, MRBC_CLASS(TypeError), "no implicit conversion into Integer");
    return 0;
  }
  if (name) {
    picorb_regexp *re = get_regexp(&md->regexp);
    int g = picorb_rx_group_named(re->prog, md->caps, (const uint8_t *)name, nlen);
    if (g < 0) {
      mrbc_raisef(vm, MRBC_CLASS(IndexError), "undefined group name reference: %s", name);
      return 0;
    }
    *idx = g;
    return 1;
  }
  mrbc_int_t n = md->nsave / 2;
  *idx = arg->i;
  if (*idx < 0) *idx += n;
  return 0 <= *idx && *idx < n;
}

/* the group the first argument stands for (md_resolve) */
static int
md_index(mrbc_vm *vm, picorb_match_data *md, mrbc_value v[], int argc, mrbc_int_t *idx)
{
  if (argc < 1) {
    mrbc_raise(vm, MRBC_CLASS(ArgumentError), "wrong number of arguments");
    return 0;
  }
  return md_resolve(vm, md, &v[1], idx);
}

/* Regexp#names -> the group names in order, each once */
static void
c_regexp_names(mrbc_vm *vm, mrbc_value v[], int argc)
{
  picorb_regexp *re = get_regexp(&v[0]);
  int n = (int)re->prog[1] / 2;
  mrbc_value ary = mrbc_array_new(vm, 0);
  for (int g = 1; g < n; g++) {
    size_t len;
    const uint8_t *name = regex_group_name(re->prog, g, &len);
    if (name && picorb_rx_name_is_first(re->prog, g)) {
      mrbc_value s = mrbc_string_new(vm, name, (int)len);
      mrbc_array_push(&ary, &s);
    }
  }
  SET_RETURN(ary);
}

/* Regexp#named_captures -> {name => [group, ...]} */
static void
c_regexp_named_captures(mrbc_vm *vm, mrbc_value v[], int argc)
{
  picorb_regexp *re = get_regexp(&v[0]);
  int n = (int)re->prog[1] / 2;
  mrbc_value hash = mrbc_hash_new(vm, 0);
  for (int g = 1; g < n; g++) {
    size_t len;
    const uint8_t *name = regex_group_name(re->prog, g, &len);
    if (!name) continue;
    mrbc_value key = mrbc_string_new(vm, name, (int)len);
    mrbc_value list = mrbc_hash_get(&hash, &key);
    if (list.tt == MRBC_TT_NIL) {
      list = mrbc_array_new(vm, 1);
      mrbc_hash_set(&hash, &key, &list);   /* the hash owns key and list now */
    } else {
      mrbc_decref(&key);
    }
    mrbc_value gv = mrbc_integer_value(g);
    mrbc_array_push(&list, &gv);
  }
  SET_RETURN(hash);
}

/* MatchData#[](idx_or_name) -> String or nil */
static void
c_match_data_aref(mrbc_vm *vm, mrbc_value v[], int argc)
{
  picorb_match_data *md = get_match_data(&v[0]);
  mrbc_int_t idx;
  if (!md_index(vm, md, v, argc, &idx)) {
    if (!mrbc_israised(vm)) SET_NIL_RETURN();
    return;
  }
  mrbc_value s = md_group(vm, md, (int)idx);
  SET_RETURN(s);
}

/* groups from..nsave/2-1 as an Array */
static mrbc_value
md_groups(mrbc_vm *vm, picorb_match_data *md, int from)
{
  int n = md->nsave / 2;
  mrbc_value ary = mrbc_array_new(vm, n - from);
  for (int i = from; i < n; i++) {
    mrbc_value s = md_group(vm, md, i);
    mrbc_array_push(&ary, &s);
  }
  return ary;
}

/* MatchData#to_a -> Array */
static void
c_match_data_to_a(mrbc_vm *vm, mrbc_value v[], int argc)
{
  mrbc_value ary = md_groups(vm, get_match_data(&v[0]), 0);
  SET_RETURN(ary);
}

/* MatchData#captures -> Array of the groups after 0 */
static void
c_match_data_captures(mrbc_vm *vm, mrbc_value v[], int argc)
{
  mrbc_value ary = md_groups(vm, get_match_data(&v[0]), 1);
  SET_RETURN(ary);
}

/* MatchData#length, #size -> Integer */
static void
c_match_data_length(mrbc_vm *vm, mrbc_value v[], int argc)
{
  SET_INT_RETURN(get_match_data(&v[0])->nsave / 2);
}

/* MatchData#string -> the subject */
static void
c_match_data_string(mrbc_vm *vm, mrbc_value v[], int argc)
{
  picorb_match_data *md = get_match_data(&v[0]);
  mrbc_incref(&md->str);
  SET_RETURN(md->str);
}

/* MatchData#regexp -> Regexp */
static void
c_match_data_regexp(mrbc_vm *vm, mrbc_value v[], int argc)
{
  picorb_match_data *md = get_match_data(&v[0]);
  mrbc_incref(&md->regexp);
  SET_RETURN(md->regexp);
}

/* MatchData#pre_match -> String before the match */
static void
c_match_data_pre_match(mrbc_vm *vm, mrbc_value v[], int argc)
{
  picorb_match_data *md = get_match_data(&v[0]);
  mrbc_value s = mrbc_string_new(vm, mrbc_string_cstr(&md->str), md->caps[0]);
  SET_RETURN(s);
}

/* MatchData#post_match -> String after the match */
static void
c_match_data_post_match(mrbc_vm *vm, mrbc_value v[], int argc)
{
  picorb_match_data *md = get_match_data(&v[0]);
  int32_t e = md->caps[1];
  mrbc_value s = mrbc_string_new(vm, mrbc_string_cstr(&md->str) + e, mrbc_string_size(&md->str) - e);
  SET_RETURN(s);
}

/* the group of begin, end, offset and byteoffset. 0 with IndexError raised
 * when out of range, and for a negative number, which only [] counts from
 * the end */
static int
md_offset_index(mrbc_vm *vm, picorb_match_data *md, mrbc_value v[], int argc, mrbc_int_t *idx)
{
  int negative = 0 < argc && v[1].tt == MRBC_TT_INTEGER && v[1].i < 0;
  if (!negative && md_index(vm, md, v, argc, idx)) return 1;
  if (!mrbc_israised(vm)) mrbc_raise(vm, MRBC_CLASS(IndexError), "index out of matches");
  return 0;
}

/* MatchData#begin(idx), #end(idx) -> character offset or nil */
static void
md_offset(mrbc_vm *vm, mrbc_value v[], int argc, int slot)
{
  picorb_match_data *md = get_match_data(&v[0]);
  mrbc_int_t idx;
  if (!md_offset_index(vm, md, v, argc, &idx)) return;
  int32_t off = md->caps[2 * idx + slot];
  if (off < 0) SET_NIL_RETURN(); else SET_INT_RETURN(md_char_offset(md, off));
}

static void
c_match_data_begin(mrbc_vm *vm, mrbc_value v[], int argc)
{
  md_offset(vm, v, argc, 0);
}

static void
c_match_data_end(mrbc_vm *vm, mrbc_value v[], int argc)
{
  md_offset(vm, v, argc, 1);
}

/* the pair of offset and byteoffset: [nil, nil] for a group that took no
 * part in the match */
static void
md_offset_pair(mrbc_vm *vm, mrbc_value v[], int argc, int bytes)
{
  picorb_match_data *md = get_match_data(&v[0]);
  mrbc_int_t idx;
  if (!md_offset_index(vm, md, v, argc, &idx)) return;
  mrbc_value pair = mrbc_array_new(vm, 2);
  for (int slot = 0; slot < 2; slot++) {
    int32_t off = md->caps[2 * idx + slot];
    mrbc_value e = mrbc_nil_value();
    if (0 <= off) e = mrbc_integer_value(bytes ? off : md_char_offset(md, off));
    mrbc_array_push(&pair, &e);
  }
  SET_RETURN(pair);
}

/* MatchData#offset(idx) -> [begin, end] */
static void
c_match_data_offset(mrbc_vm *vm, mrbc_value v[], int argc)
{
  md_offset_pair(vm, v, argc, 0);
}

/* MatchData#to_s -> the whole match */
static void
c_match_data_to_s(mrbc_vm *vm, mrbc_value v[], int argc)
{
  mrbc_value s = md_group(vm, get_match_data(&v[0]), 0);
  SET_RETURN(s);
}

/* append the inspect form of one group: "text" or nil */
static void
md_inspect_group(mrbc_vm *vm, mrbc_value *result, picorb_match_data *md, int idx)
{
  mrbc_value s = md_group(vm, md, idx);
  if (s.tt == MRBC_TT_NIL) {
    mrbc_string_append_cstr(result, "nil");
    return;
  }
  mrbc_string_append_cstr(result, "\"");
  mrbc_string_append(result, &s);
  mrbc_string_append_cstr(result, "\"");
  mrbc_decref(&s);
}

/* MatchData#inspect -> #<MatchData "ab" 1:"a" 2:nil> */
static void
c_match_data_inspect(mrbc_vm *vm, mrbc_value v[], int argc)
{
  picorb_match_data *md = get_match_data(&v[0]);
  mrbc_value result = mrbc_string_new_cstr(vm, "#<MatchData ");
  md_inspect_group(vm, &result, md, 0);
  int n = md->nsave / 2;
  for (int i = 1; i < n; i++) {
    char buf[16];
    snprintf(buf, sizeof(buf), " %d:", i);
    mrbc_string_append_cstr(&result, buf);
    md_inspect_group(vm, &result, md, i);
  }
  mrbc_string_append_cstr(&result, ">");
  SET_RETURN(result);
}

/* ---- String ---- */

/* The Regexp an argument stands for. A String is compiled into a
 * temporary the caller releases with release_regexp; *temp says so.
 * nil after raising. */
static mrbc_value
ensure_regexp(mrbc_vm *vm, const mrbc_value *pattern, int *temp)
{
  *temp = 0;
  if (regexp_p(pattern)) return *pattern;
  if (pattern->tt == MRBC_TT_STRING) {
    *temp = 1;
    return regexp_new(vm, mrbc_string_cstr(pattern), mrbc_string_size(pattern), 0, 0);
  }
  mrbc_raise(vm, MRBC_CLASS(TypeError), "wrong argument type (expected Regexp)");
  return mrbc_nil_value();
}

static void
release_regexp(mrbc_value *re, int temp)
{
  if (temp && re->tt == MRBC_TT_OBJECT) mrbc_decref(re);
}

/* String#match(pattern, pos = 0) -> MatchData or nil */
static void
c_string_match(mrbc_vm *vm, mrbc_value v[], int argc)
{
  mrbc_int_t pos;
  int temp;
  if (argc < 1) { mrbc_raise(vm, MRBC_CLASS(ArgumentError), "wrong number of arguments"); return; }
  if (!pos_arg(vm, v, argc, &pos)) return;
  mrbc_value re = ensure_regexp(vm, &v[1], &temp);
  if (re.tt != MRBC_TT_OBJECT) return;
  mrbc_value md = regexp_match_at(vm, &re, &v[0], pos);
  release_regexp(&re, temp);
  SET_RETURN(md);
}

/* String#match?(pattern, pos = 0) -> true or false */
static void
c_string_match_p(mrbc_vm *vm, mrbc_value v[], int argc)
{
  mrbc_int_t pos;
  int temp;
  if (argc < 1) { mrbc_raise(vm, MRBC_CLASS(ArgumentError), "wrong number of arguments"); return; }
  if (!pos_arg(vm, v, argc, &pos)) return;
  mrbc_value re = ensure_regexp(vm, &v[1], &temp);
  if (re.tt != MRBC_TT_OBJECT) return;
  int hit = regexp_test_at(vm, &re, &v[0], pos);
  release_regexp(&re, temp);
  if (hit) SET_TRUE_RETURN(); else SET_FALSE_RETURN();
}

/* String#=~(pattern) -> Integer or nil */
static void
c_string_match_op(mrbc_vm *vm, mrbc_value v[], int argc)
{
  int temp;
  if (argc < 1) { mrbc_raise(vm, MRBC_CLASS(ArgumentError), "wrong number of arguments"); return; }
  mrbc_value re = ensure_regexp(vm, &v[1], &temp);
  if (re.tt != MRBC_TT_OBJECT) return;
  long c = regexp_index_of(vm, &re, &v[0]);
  release_regexp(&re, temp);
  if (c < 0) SET_NIL_RETURN(); else SET_INT_RETURN((mrbc_int_t)c);
}

/* ---- sub, scan, split: the C side of mrblib/regexp.rb ---- */

/* Run re over str from byte offset bpos; *bytes says how the match ran.
 * 0 when nothing matches or the pairing was refused (raised). */
static int
regexp_run_bytes(mrbc_vm *vm, picorb_regexp *re, const mrbc_value *str, mrbc_int_t bpos, int32_t *caps, int first_only, int *bytes)
{
  size_t len = (size_t)mrbc_string_size(str);
  int by = regexp_bytes_p(vm, re, str);
  if (by < 0) return 0;
  if (bytes) *bytes = by;
  if (bpos < 0 || (size_t)bpos > len) return 0;
  int hit = regex_exec(re->prog, (const uint8_t *)mrbc_string_cstr(str), len, (size_t)bpos, caps, first_only != 0, by != 0, re->scratch);
  if (!hit) regexp_exec_failed(vm, re);
  return hit;
}

/* Regexp#__bmatch(str, byte_pos) -> MatchData or nil */
static void
c_regexp_bmatch(mrbc_vm *vm, mrbc_value v[], int argc)
{
  if (argc < 2 || v[1].tt != MRBC_TT_STRING || v[2].tt != MRBC_TT_INTEGER) {
    mrbc_raise(vm, MRBC_CLASS(TypeError), "__bmatch wants a String and an Integer");
    return;
  }
  picorb_regexp *re = get_regexp(&v[0]);
  int32_t caps[PICORB_RX_MAX_NSAVE];
  int bytes = 0;
  if (!regexp_run_bytes(vm, re, &v[1], v[2].i, caps, 0, &bytes)) { SET_NIL_RETURN(); return; }
  mrbc_value md = match_data_new(vm, &v[0], &v[1], caps, (int)re->prog[1], bytes);
  SET_RETURN(md);
}

/* Regexp#__smatch(str, byte_pos, anchored, fixed_anchor) -> MatchData or
 * nil, for StringScanner (picoruby-strscan); see src/mruby/regexp.c */
static void
c_regexp_smatch(mrbc_vm *vm, mrbc_value v[], int argc)
{
  if (argc < 4 || v[1].tt != MRBC_TT_STRING || v[2].tt != MRBC_TT_INTEGER) {
    mrbc_raise(vm, MRBC_CLASS(TypeError), "__smatch wants a String and an Integer");
    return;
  }
  picorb_regexp *re = get_regexp(&v[0]);
  size_t len = (size_t)mrbc_string_size(&v[1]);
  mrbc_int_t bpos = v[2].i;
  if (bpos < 0 || (size_t)bpos > len) { SET_NIL_RETURN(); return; }
  int by = regexp_bytes_p(vm, re, &v[1]);
  if (by < 0) return;
  int anchored = v[3].tt != MRBC_TT_NIL && v[3].tt != MRBC_TT_FALSE;
  int fixed = v[4].tt != MRBC_TT_NIL && v[4].tt != MRBC_TT_FALSE;
  size_t off = fixed ? 0 : (size_t)bpos;
  int32_t caps[PICORB_RX_MAX_NSAVE];
  const uint8_t *s = (const uint8_t *)mrbc_string_cstr(&v[1]);
  if (!regex_exec_at(re->prog, s + off, len - off, (size_t)bpos - off, caps, false, by != 0, anchored != 0, re->scratch)) {
    regexp_exec_failed(vm, re);
    SET_NIL_RETURN();
    return;
  }
  int nsave = (int)re->prog[1];
  for (int i = 0; i < nsave; i++) {
    if (caps[i] >= 0) caps[i] += (int32_t)off;
  }
  mrbc_value md = match_data_new(vm, &v[0], &v[1], caps, nsave, by);
  SET_RETURN(md);
}

/* Regexp#__bytes? -> the pattern was compiled by byte (n) */
static void
c_regexp_bytes_p(mrbc_vm *vm, mrbc_value v[], int argc)
{
  SET_BOOL_RETURN((regex_prog_flags(get_regexp(&v[0])->prog) & (int)REGEX_BYTES) != 0);
}

/* Regexp#__has_high? -> the pattern spelled a byte, character or escape
 * past 0x7F */
static void
c_regexp_has_high_p(mrbc_vm *vm, mrbc_value v[], int argc)
{
  SET_BOOL_RETURN((regex_prog_flags(get_regexp(&v[0])->prog) & (int)REGEX_HAS_HIGH) != 0);
}

/* MatchData#__bytes? -> the match ran by byte, and begin, end and
 * offset are byte offsets */
static void
c_match_data_bytes_p(mrbc_vm *vm, mrbc_value v[], int argc)
{
  SET_BOOL_RETURN(get_match_data(&v[0])->bytes != 0);
}

/* MatchData#__literal? -> false: sub and gsub on mruby/c always make a
 * Regexp, so a MatchData has one */
static void
c_match_data_literal_p(mrbc_vm *vm, mrbc_value v[], int argc)
{
  SET_FALSE_RETURN();
}

/* String#__binary? -> false: mruby/c has no binary Strings */
static void
c_string_binary_p(mrbc_vm *vm, mrbc_value v[], int argc)
{
  SET_FALSE_RETURN();
}

/* String#__has_high? -> the String holds a byte past 0x7F */
static void
c_string_has_high_p(mrbc_vm *vm, mrbc_value v[], int argc)
{
  SET_BOOL_RETURN(picorb_rx_has_high((const uint8_t *)mrbc_string_cstr(&v[0]), (size_t)mrbc_string_size(&v[0])));
}

/* MatchData#byteoffset(idx) -> [begin, end] in bytes */
static void
c_match_data_byteoffset(mrbc_vm *vm, mrbc_value v[], int argc)
{
  md_offset_pair(vm, v, argc, 1);
}

typedef struct {
  mrbc_vm *vm;
  mrbc_value out;            /* the String or Array being built */
  const mrbc_value *subject; /* the String scanned */
} build_ctx;

static void
emit_to_str(void *p, const uint8_t *s, size_t n)
{
  build_ctx *c = (build_ctx *)p;
  if (n) mrbc_string_append_cbuf(&c->out, s, (int)n);
}

/* Regexp.escape(str) -> String */
static void
c_regexp_escape(mrbc_vm *vm, mrbc_value v[], int argc)
{
  if (argc < 1 || v[1].tt != MRBC_TT_STRING) {
    mrbc_raise(vm, MRBC_CLASS(TypeError), "no implicit conversion into String");
    return;
  }
  build_ctx c = { vm, mrbc_string_new(vm, NULL, 0), &v[1] };
  picorb_rx_escape((const uint8_t *)mrbc_string_cstr(&v[1]), (size_t)mrbc_string_size(&v[1]), emit_to_str, &c);
  SET_RETURN(c.out);
}

/* the Regexp in v[1], or NULL after raising */
static picorb_regexp *
regexp_arg(mrbc_vm *vm, mrbc_value v[], int argc, int need)
{
  if (argc < need || !regexp_p(&v[1])) {
    mrbc_raise(vm, MRBC_CLASS(TypeError), "wrong argument type (expected Regexp)");
    return NULL;
  }
  return get_regexp(&v[1]);
}

/* String#__sub(re, replacement, global) -> String, or nil without a match */
static void
c_string_sub_c(mrbc_vm *vm, mrbc_value v[], int argc)
{
  picorb_regexp *re = regexp_arg(vm, v, argc, 3);
  if (!re) return;
  if (v[2].tt != MRBC_TT_STRING) {
    mrbc_raise(vm, MRBC_CLASS(TypeError), "no implicit conversion into String");
    return;
  }
  int global = v[3].tt == MRBC_TT_TRUE;
  int bytes = regexp_bytes_p(vm, re, &v[0]);
  if (bytes < 0) return;
  build_ctx c = { vm, mrbc_string_new(vm, NULL, 0), &v[0] };
  int32_t last[PICORB_RX_MAX_NSAVE];
  const uint8_t *bad_name = NULL;
  size_t bad_len = 0;
  int n = picorb_rx_sub(re->prog, re->scratch, (const uint8_t *)mrbc_string_cstr(&v[0]), (size_t)mrbc_string_size(&v[0]),
                        (const uint8_t *)mrbc_string_cstr(&v[2]), (size_t)mrbc_string_size(&v[2]), global != 0, bytes != 0, last,
                        emit_to_str, &c, &bad_name, &bad_len);
  if (n < 0) {
    char name[65];
    if (bad_len > 64) bad_len = 64;
    memcpy(name, bad_name, bad_len);
    name[bad_len] = '\0';
    mrbc_decref(&c.out);
    mrbc_raisef(vm, MRBC_CLASS(IndexError), "undefined group name reference: %s", name);
    return;
  }
  if (regexp_exec_failed(vm, re)) { mrbc_decref(&c.out); return; }
  set_last_match(n ? match_data_new(vm, &v[1], &v[0], last, (int)re->prog[1], bytes) : mrbc_nil_value());
  if (n) {
    SET_RETURN(c.out);
  } else {
    mrbc_decref(&c.out);
    SET_NIL_RETURN();
  }
}

/* one scan match: the text, or the Array of groups when there are any */
static void
scan_match(void *p, const int32_t *caps, int nsave)
{
  build_ctx *c = (build_ctx *)p;
  const char *s = mrbc_string_cstr(c->subject);
  if (nsave <= 2) {
    mrbc_value m = mrbc_string_new(c->vm, s + caps[0], caps[1] - caps[0]);
    mrbc_array_push(&c->out, &m);
    return;
  }
  mrbc_value groups = mrbc_array_new(c->vm, nsave / 2 - 1);
  for (int g = 1; 2 * g + 1 < nsave; g++) {
    int32_t b = caps[2 * g], e = caps[2 * g + 1];
    mrbc_value item = b < 0 ? mrbc_nil_value() : mrbc_string_new(c->vm, s + b, e - b);
    mrbc_array_push(&groups, &item);
  }
  mrbc_array_push(&c->out, &groups);
}

/* String#__scan(re) -> Array */
static void
c_string_scan_c(mrbc_vm *vm, mrbc_value v[], int argc)
{
  picorb_regexp *re = regexp_arg(vm, v, argc, 1);
  if (!re) return;
  int bytes = regexp_bytes_p(vm, re, &v[0]);
  if (bytes < 0) return;
  build_ctx c = { vm, mrbc_array_new(vm, 0), &v[0] };
  int32_t last[PICORB_RX_MAX_NSAVE];
  int n = picorb_rx_scan(re->prog, re->scratch, (const uint8_t *)mrbc_string_cstr(&v[0]), (size_t)mrbc_string_size(&v[0]), bytes != 0, last, scan_match, &c);
  if (regexp_exec_failed(vm, re)) { mrbc_decref(&c.out); return; }
  set_last_match(n ? match_data_new(vm, &v[1], &v[0], last, (int)re->prog[1], bytes) : mrbc_nil_value());
  SET_RETURN(c.out);
}

static void
split_piece(void *p, size_t b, size_t e)
{
  build_ctx *c = (build_ctx *)p;
  mrbc_value piece = mrbc_string_new(c->vm, mrbc_string_cstr(c->subject) + b, (int)(e - b));
  mrbc_array_push(&c->out, &piece);
}

/* String#__split(re, limit) -> Array */
static void
c_string_split_c(mrbc_vm *vm, mrbc_value v[], int argc)
{
  picorb_regexp *re = regexp_arg(vm, v, argc, 2);
  if (!re) return;
  if (v[2].tt != MRBC_TT_INTEGER) {
    mrbc_raise(vm, MRBC_CLASS(TypeError), "no implicit conversion into Integer");
    return;
  }
  mrbc_int_t limit = v[2].i;
  int bytes = regexp_bytes_p(vm, re, &v[0]);
  if (bytes < 0) return;
  build_ctx c = { vm, mrbc_array_new(vm, 0), &v[0] };
  picorb_rx_split(re->prog, re->scratch, (const uint8_t *)mrbc_string_cstr(&v[0]), (size_t)mrbc_string_size(&v[0]), (long)limit, bytes != 0, split_piece, &c);
  if (regexp_exec_failed(vm, re)) { mrbc_decref(&c.out); return; }
  if (limit == 0) {
    /* trailing empty pieces go, as in CRuby */
    while (mrbc_array_size(&c.out) > 0) {
      mrbc_value *last = mrbc_array_get_p(&c.out, mrbc_array_size(&c.out) - 1);
      if (last->tt != MRBC_TT_STRING || mrbc_string_size(last) != 0) break;
      mrbc_value gone = mrbc_array_pop(&c.out);
      mrbc_decref(&gone);
    }
  }
  SET_RETURN(c.out);
}

/* String#replace(str) -> self; mruby/c has none of its own */
static void
c_string_replace(mrbc_vm *vm, mrbc_value v[], int argc)
{
  if (argc < 1 || v[1].tt != MRBC_TT_STRING) {
    mrbc_raise(vm, MRBC_CLASS(TypeError), "no implicit conversion into String");
    return;
  }
  mrbc_string_clear(&v[0]);
  mrbc_string_append(&v[0], &v[1]);
  /* v[0] stays the return value: self */
}

/* ---- the readings of $~ the compiler emits: $& $1 $` $' $+ ---- */

/* MatchData#__group(n) -> String or nil */
static void
c_match_data_group_ref(mrbc_vm *vm, mrbc_value v[], int argc)
{
  picorb_match_data *md = get_match_data(&v[0]);
  mrbc_int_t idx;
  if (!md_index(vm, md, v, argc, &idx)) {
    if (!mrbc_israised(vm)) SET_NIL_RETURN();
    return;
  }
  mrbc_value s = md_group(vm, md, (int)idx);
  SET_RETURN(s);
}

/* MatchData#__last_group -> the highest group that took part, or nil */
static void
c_match_data_last_group(mrbc_vm *vm, mrbc_value v[], int argc)
{
  picorb_match_data *md = get_match_data(&v[0]);
  for (int i = md->nsave / 2 - 1; i >= 1; i--) {
    if (md->caps[2 * i] >= 0) {
      mrbc_value s = md_group(vm, md, i);
      SET_RETURN(s);
      return;
    }
  }
  SET_NIL_RETURN();
}

/* ---- index, rindex, [], slice, partition, rpartition ---- */

/* The VM's own C functions for index, [] and slice, found at init;
 * they take every pattern that is not a Regexp. */
static mrbc_func_t orig_index;
static mrbc_func_t orig_aref;
static mrbc_func_t orig_slice;

static mrbc_func_t
find_original(const char *name)
{
  mrbc_method m;
  if (mrbc_find_method(&m, MRBC_CLASS(String), mrbc_str_to_symid(name)) == NULL) return NULL;
  return m.c_func ? m.func : NULL;
}

static void
no_original(mrbc_vm *vm, const char *name)
{
  mrbc_raisef(vm, MRBC_CLASS(NoMethodError), "String#%s takes a Regexp only here", name);
}

/* character offset of byte offset boff in str */
static mrbc_int_t
char_offset(const mrbc_value *str, int32_t boff)
{
  return (mrbc_int_t)picorb_utf8_byte_to_char((const uint8_t *)mrbc_string_cstr(str), (size_t)mrbc_string_size(str), boff);
}

/* the offset where the match md starts, as md reports offsets */
static mrbc_int_t
match_start(mrbc_value *md)
{
  picorb_match_data *m = get_match_data(md);
  return md_char_offset(m, m->caps[0]);
}

/* the optional position argument v[n], or dflt */
static int
int_arg(mrbc_vm *vm, mrbc_value v[], int argc, int n, mrbc_int_t dflt, mrbc_int_t *out)
{
  *out = dflt;
  if (argc < n) return 1;
  if (v[n].tt != MRBC_TT_INTEGER) {
    mrbc_raise(vm, MRBC_CLASS(TypeError), "no implicit conversion into Integer");
    return 0;
  }
  *out = v[n].i;
  return 1;
}

/* String#index(pattern, pos = 0) -> character offset or nil */
static void
c_string_index_w(mrbc_vm *vm, mrbc_value v[], int argc)
{
  if (argc < 1 || !regexp_p(&v[1])) {
    if (orig_index) orig_index(vm, v, argc); else no_original(vm, "index");
    return;
  }
  mrbc_int_t pos;
  if (!int_arg(vm, v, argc, 2, 0, &pos)) return;
  mrbc_value md = regexp_match_at(vm, &v[1], &v[0], pos);
  if (md.tt != MRBC_TT_OBJECT) { SET_NIL_RETURN(); return; }
  mrbc_int_t c = match_start(&md);
  mrbc_decref(&md);
  SET_INT_RETURN(c);
}

/* the last match starting at offset cpos or before (a character offset,
 * or a byte offset for a match by byte): MatchData or nil; $~ follows */
static mrbc_value
regexp_rmatch_at(mrbc_vm *vm, mrbc_value *re_obj, const mrbc_value *str, mrbc_int_t cpos)
{
  picorb_regexp *re = get_regexp(re_obj);
  const uint8_t *s = (const uint8_t *)mrbc_string_cstr(str);
  size_t len = (size_t)mrbc_string_size(str);
  int bytes = regexp_bytes_p(vm, re, str);
  if (bytes < 0) return mrbc_nil_value();
  long chars = bytes ? (long)len : picorb_utf8_length(s, len);
  if (cpos < 0) cpos += chars;
  if (cpos < 0) {
    set_last_match(mrbc_nil_value());
    return mrbc_nil_value();
  }
  if (cpos > chars) cpos = chars;
  long b = bytes ? (long)cpos : picorb_utf8_char_to_byte(s, len, (long)cpos);
  int32_t caps[PICORB_RX_MAX_NSAVE];
  int hit = picorb_rx_rindex(re->prog, re->scratch, s, len, (size_t)b, bytes != 0, caps);
  if (regexp_exec_failed(vm, re)) return mrbc_nil_value();
  if (!hit) {
    set_last_match(mrbc_nil_value());
    return mrbc_nil_value();
  }
  mrbc_value md = match_data_new(vm, re_obj, str, caps, (int)re->prog[1], bytes);
  if (md.tt == MRBC_TT_OBJECT) {
    mrbc_incref(&md);
    set_last_match(md);
  }
  return md;
}

/* the last occurrence of a String needle starting at byte offset max_start or before, or -1 */
static long
rindex_bytes(const mrbc_value *str, const mrbc_value *needle, long max_start)
{
  long len = mrbc_string_size(str), nlen = mrbc_string_size(needle);
  if (max_start > len - nlen) max_start = len - nlen;
  for (long b = max_start; b >= 0; b--) {
    if (memcmp(mrbc_string_cstr(str) + b, mrbc_string_cstr(needle), (size_t)nlen) == 0) return b;
  }
  return -1;
}

/* String#rindex(pattern, pos = length) -> character offset or nil */
static void
c_string_rindex(mrbc_vm *vm, mrbc_value v[], int argc)
{
  if (argc < 1) {
    mrbc_raise(vm, MRBC_CLASS(ArgumentError), "wrong number of arguments");
    return;
  }
  const uint8_t *s = (const uint8_t *)mrbc_string_cstr(&v[0]);
  size_t len = (size_t)mrbc_string_size(&v[0]);
  long chars = picorb_utf8_length(s, len);
  mrbc_int_t pos;
  if (!int_arg(vm, v, argc, 2, (mrbc_int_t)chars, &pos)) return;
  if (regexp_p(&v[1])) {
    mrbc_value md = regexp_rmatch_at(vm, &v[1], &v[0], pos);
    if (md.tt != MRBC_TT_OBJECT) { SET_NIL_RETURN(); return; }
    mrbc_int_t c = match_start(&md);
    mrbc_decref(&md);
    SET_INT_RETURN(c);
    return;
  }
  if (v[1].tt != MRBC_TT_STRING) {
    mrbc_raise(vm, MRBC_CLASS(TypeError), "no implicit conversion into String");
    return;
  }
  if (pos < 0) pos += chars;
  if (pos < 0) { SET_NIL_RETURN(); return; }
  if (pos > chars) pos = chars;
  long b = rindex_bytes(&v[0], &v[1], picorb_utf8_char_to_byte(s, len, (long)pos));
  if (b < 0) SET_NIL_RETURN(); else SET_INT_RETURN(char_offset(&v[0], (int32_t)b));
}

/* String#[](re, capture = 0), #slice -> String or nil */
static void
aref_common(mrbc_vm *vm, mrbc_value v[], int argc, mrbc_func_t orig, const char *name)
{
  if (argc == 1 && v[1].tt == MRBC_TT_STRING) {
    /* str["needle"]: the needle when it occurs, else nil; mruby/c's own [] has no String form */
    if (mrbc_string_index(&v[0], &v[1], 0) < 0) { SET_NIL_RETURN(); return; }
    mrbc_value s = mrbc_string_dup(vm, &v[1]);
    SET_RETURN(s);
    return;
  }
  if (argc < 1 || !regexp_p(&v[1])) {
    if (orig) orig(vm, v, argc); else no_original(vm, name);
    return;
  }
  mrbc_value md = regexp_match_at(vm, &v[1], &v[0], 0);
  if (md.tt != MRBC_TT_OBJECT) { SET_NIL_RETURN(); return; }
  picorb_match_data *m = get_match_data(&md);
  mrbc_int_t idx = 0;
  mrbc_value s = mrbc_nil_value();
  if (argc < 2 || md_resolve(vm, m, &v[2], &idx)) s = md_group(vm, m, (int)idx);
  mrbc_decref(&md);
  if (mrbc_israised(vm)) return;
  SET_RETURN(s);
}

static void
c_string_aref_w(mrbc_vm *vm, mrbc_value v[], int argc)
{
  aref_common(vm, v, argc, orig_aref, "[]");
}

static void
c_string_slice_w(mrbc_vm *vm, mrbc_value v[], int argc)
{
  aref_common(vm, v, argc, orig_slice, "slice");
}

/* [before, match, after] for the match at bytes b..e, or the no-match triple */
static mrbc_value
partition_result(mrbc_vm *vm, const mrbc_value *str, long b, long e, int from_right)
{
  mrbc_value ary = mrbc_array_new(vm, 3);
  mrbc_value parts[3];
  const char *s = mrbc_string_cstr(str);
  long len = mrbc_string_size(str);
  if (b < 0) {
    parts[0] = from_right ? mrbc_string_new(vm, NULL, 0) : mrbc_string_new(vm, s, (int)len);
    parts[1] = mrbc_string_new(vm, NULL, 0);
    parts[2] = from_right ? mrbc_string_new(vm, s, (int)len) : mrbc_string_new(vm, NULL, 0);
  } else {
    parts[0] = mrbc_string_new(vm, s, (int)b);
    parts[1] = mrbc_string_new(vm, s + b, (int)(e - b));
    parts[2] = mrbc_string_new(vm, s + e, (int)(len - e));
  }
  for (int i = 0; i < 3; i++) mrbc_array_push(&ary, &parts[i]);
  return ary;
}

/* String#partition(pattern), #rpartition(pattern) */
static void
partition_common(mrbc_vm *vm, mrbc_value v[], int argc, int from_right)
{
  if (argc < 1) {
    mrbc_raise(vm, MRBC_CLASS(ArgumentError), "wrong number of arguments");
    return;
  }
  long b = -1, e = -1;
  if (regexp_p(&v[1])) {
    long len = mrbc_string_size(&v[0]);
    mrbc_value md = from_right ? regexp_rmatch_at(vm, &v[1], &v[0], picorb_utf8_length((const uint8_t *)mrbc_string_cstr(&v[0]), (size_t)len))
                               : regexp_match_at(vm, &v[1], &v[0], 0);
    if (md.tt == MRBC_TT_OBJECT) {
      b = get_match_data(&md)->caps[0];
      e = get_match_data(&md)->caps[1];
      mrbc_decref(&md);
    }
  } else if (v[1].tt == MRBC_TT_STRING) {
    b = from_right ? rindex_bytes(&v[0], &v[1], mrbc_string_size(&v[0]))
                   : mrbc_string_index(&v[0], &v[1], 0);
    if (b >= 0) e = b + mrbc_string_size(&v[1]);
  } else {
    mrbc_raise(vm, MRBC_CLASS(TypeError), "wrong argument type (expected Regexp or String)");
    return;
  }
  mrbc_value ary = partition_result(vm, &v[0], b, e, from_right);
  SET_RETURN(ary);
}

static void
c_string_partition(mrbc_vm *vm, mrbc_value v[], int argc)
{
  partition_common(vm, v, argc, 0);
}

static void
c_string_rpartition(mrbc_vm *vm, mrbc_value v[], int argc)
{
  partition_common(vm, v, argc, 1);
}

/* ---- init ---- */

void
mrbc_regexp_init(mrbc_vm *vm)
{
  class_RegexpError = mrbc_define_class(vm, "RegexpError", MRBC_CLASS(StandardError));

  class_Regexp = mrbc_define_class(vm, "Regexp", mrbc_class_object);
  mrbc_define_destructor(class_Regexp, regexp_destructor);
  mrbc_define_method(vm, class_Regexp, "compile",   c_regexp_compile);
  mrbc_define_method(vm, class_Regexp, "new",       c_regexp_compile);
  mrbc_define_method(vm, class_Regexp, "dup",       c_regexp_dup);
  mrbc_define_method(vm, class_Regexp, "match",     c_regexp_match);
  mrbc_define_method(vm, class_Regexp, "match?",    c_regexp_match_p);
  mrbc_define_method(vm, class_Regexp, "===",       c_regexp_eqq);
  mrbc_define_method(vm, class_Regexp, "=~",        c_regexp_match_op);
  mrbc_define_method(vm, class_Regexp, "source",    c_regexp_source);
  mrbc_define_method(vm, class_Regexp, "to_s",      c_regexp_to_s);
  mrbc_define_method(vm, class_Regexp, "inspect",   c_regexp_inspect);
  mrbc_define_method(vm, class_Regexp, "casefold?", c_regexp_casefold_p);
  mrbc_define_method(vm, class_Regexp, "options",   c_regexp_options);
  mrbc_define_method(vm, class_Regexp, "names",     c_regexp_names);
  mrbc_define_method(vm, class_Regexp, "named_captures", c_regexp_named_captures);

  class_MatchData = mrbc_define_class(vm, "MatchData", mrbc_class_object);
  mrbc_define_destructor(class_MatchData, match_data_destructor);
  mrbc_define_method(vm, class_MatchData, "dup",        c_match_data_dup);
  mrbc_define_method(vm, class_MatchData, "[]",         c_match_data_aref);
  mrbc_define_method(vm, class_MatchData, "to_a",       c_match_data_to_a);
  mrbc_define_method(vm, class_MatchData, "captures",   c_match_data_captures);
  mrbc_define_method(vm, class_MatchData, "length",     c_match_data_length);
  mrbc_define_method(vm, class_MatchData, "size",       c_match_data_length);
  mrbc_define_method(vm, class_MatchData, "string",     c_match_data_string);
  mrbc_define_method(vm, class_MatchData, "regexp",     c_match_data_regexp);
  mrbc_define_method(vm, class_MatchData, "pre_match",  c_match_data_pre_match);
  mrbc_define_method(vm, class_MatchData, "post_match", c_match_data_post_match);
  mrbc_define_method(vm, class_MatchData, "begin",      c_match_data_begin);
  mrbc_define_method(vm, class_MatchData, "end",        c_match_data_end);
  mrbc_define_method(vm, class_MatchData, "offset",     c_match_data_offset);
  mrbc_define_method(vm, class_MatchData, "to_s",       c_match_data_to_s);
  mrbc_define_method(vm, class_MatchData, "inspect",    c_match_data_inspect);

  mrbc_class *string_class = MRBC_CLASS(String);
  mrbc_define_method(vm, string_class, "match",  c_string_match);
  mrbc_define_method(vm, string_class, "match?", c_string_match_p);
  mrbc_define_method(vm, string_class, "=~",     c_string_match_op);

  /* the C side of mrblib/regexp.rb */
  mrbc_define_method(vm, class_Regexp, "escape", c_regexp_escape);
  mrbc_define_method(vm, class_Regexp, "quote", c_regexp_escape);
  mrbc_define_method(vm, class_Regexp, "__bmatch", c_regexp_bmatch);
  mrbc_define_method(vm, class_Regexp, "__smatch", c_regexp_smatch);
  mrbc_define_method(vm, class_Regexp, "__bytes?", c_regexp_bytes_p);
  mrbc_define_method(vm, class_MatchData, "__bytes?", c_match_data_bytes_p);
  mrbc_define_method(vm, class_MatchData, "__literal?", c_match_data_literal_p);
  mrbc_define_method(vm, string_class, "__binary?", c_string_binary_p);
  mrbc_define_method(vm, class_Regexp, "__has_high?", c_regexp_has_high_p);
  mrbc_define_method(vm, string_class, "__has_high?", c_string_has_high_p);
  mrbc_define_method(vm, class_MatchData, "byteoffset", c_match_data_byteoffset);
  mrbc_define_method(vm, string_class, "__sub",   c_string_sub_c);
  mrbc_define_method(vm, string_class, "__scan",  c_string_scan_c);
  mrbc_define_method(vm, string_class, "__split", c_string_split_c);
  mrbc_define_method(vm, string_class, "replace", c_string_replace);

  /* $& $1 $` $' $+ read $~ through these */
  mrbc_define_method(vm, class_MatchData, "__group",      c_match_data_group_ref);
  mrbc_define_method(vm, class_MatchData, "__pre_match",  c_match_data_pre_match);
  mrbc_define_method(vm, class_MatchData, "__post_match", c_match_data_post_match);
  mrbc_define_method(vm, class_MatchData, "__last_group", c_match_data_last_group);

  /* index, [] and slice take a Regexp; the VM's own C functions stay
   * behind for every other pattern. rindex, partition and rpartition
   * are new here for both kinds of pattern. */
  orig_index = find_original("index");
  orig_aref = find_original("[]");
  orig_slice = find_original("slice");
  mrbc_define_method(vm, string_class, "index",      c_string_index_w);
  mrbc_define_method(vm, string_class, "[]",         c_string_aref_w);
  mrbc_define_method(vm, string_class, "slice",      c_string_slice_w);
  mrbc_define_method(vm, string_class, "rindex",     c_string_rindex);
  mrbc_define_method(vm, string_class, "partition",  c_string_partition);
  mrbc_define_method(vm, string_class, "rpartition", c_string_rpartition);
}
