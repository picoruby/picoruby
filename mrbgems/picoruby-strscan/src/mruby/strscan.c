#include "mruby.h"
#include "mruby/presym.h"
#include "mruby/string.h"

/* StringScanner.__bindex(str, pattern, byte_pos) -> Integer or nil */
static mrb_value
mrb_strscan_s_bindex(mrb_state *mrb, mrb_value klass)
{
  mrb_value str, pat;
  mrb_int pos;
  mrb_get_args(mrb, "SSi", &str, &pat, &pos);
  if (pos < 0) return mrb_nil_value();
  long i = strscan_bindex(RSTRING_PTR(str), (size_t)RSTRING_LEN(str),
                          RSTRING_PTR(pat), (size_t)RSTRING_LEN(pat), (size_t)pos);
  return i < 0 ? mrb_nil_value() : mrb_fixnum_value((mrb_int)i);
}

void
mrb_picoruby_strscan_gem_init(mrb_state *mrb)
{
  struct RClass *class_StringScanner = mrb_define_class_id(mrb, MRB_SYM(StringScanner), mrb->object_class);
  mrb_define_class_method_id(mrb, class_StringScanner, MRB_SYM(__bindex), mrb_strscan_s_bindex, MRB_ARGS_REQ(3));
}

void
mrb_picoruby_strscan_gem_final(mrb_state *mrb)
{
}
