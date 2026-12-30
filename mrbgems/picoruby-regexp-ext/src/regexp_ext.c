/*
 * regexp_ext.c -- picoruby-regexp-ext: the Unicode parts of Regexp that
 * a microcontroller build leaves out. The engine of picoruby-regexp
 * has no Unicode tables; this gem hands it the ones \X, \p{...} and
 * \b need when the VM starts.
 */
#include <mruby.h>

#include "regex_engine.h"
#include "grapheme.h"
#include "property.h"

void
mrb_picoruby_regexp_ext_gem_init(mrb_state *mrb)
{
  (void)mrb;
  regex_set_grapheme_end(grapheme_end);
  regex_set_property(property_ranges);
  regex_set_word_char(property_word);
}

void
mrb_picoruby_regexp_ext_gem_final(mrb_state *mrb)
{
  (void)mrb;
}
