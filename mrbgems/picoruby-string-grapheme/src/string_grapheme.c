/*
 * string_grapheme.c -- String#grapheme_clusters, over grapheme_end() of
 * picoruby-regexp-ext. The clusters are the ones \X of Regexp matches,
 * with one difference that CRuby has too: a binary string splits into
 * bytes, CR LF included, where /\X/n keeps CR LF together.
 */
#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

#include <mruby.h>
#include <mruby/array.h>
#include <mruby/string.h>
#include <mruby/presym.h>

#include "grapheme.h"

/* grapheme_clusters -> [String]; each part keeps the string's encoding */
static mrb_value
str_grapheme_clusters(mrb_state *mrb, mrb_value self)
{
  bool bytes = RSTR_BINARY_P(mrb_str_ptr(self));
  mrb_int len = RSTRING_LEN(self);
  /* the GC moves no object, and nothing here changes the string */
  const uint8_t *s = (const uint8_t *)RSTRING_PTR(self);
  mrb_value ary = mrb_ary_new(mrb);
  mrb_int pos = 0;
  while (pos < len) {
    int ai = mrb_gc_arena_save(mrb);
    mrb_int end = bytes ? pos + 1
                        : (mrb_int)grapheme_end(s, (size_t)len, (size_t)pos, false);
    mrb_ary_push(mrb, ary, mrb_str_byte_subseq(mrb, self, pos, end - pos));
    mrb_gc_arena_restore(mrb, ai);
    pos = end;
  }
  return ary;
}

void
mrb_picoruby_string_grapheme_gem_init(mrb_state *mrb)
{
  mrb_define_method_id(mrb, mrb->string_class, MRB_SYM(grapheme_clusters),
                       str_grapheme_clusters, MRB_ARGS_NONE());
}

void
mrb_picoruby_string_grapheme_gem_final(mrb_state *mrb)
{
  (void)mrb;
}
