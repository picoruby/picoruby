/*
 * The serialization API of the Prism that mruby-compiler holds, as
 * Prism::LibRubyParser. Each function parses a source with the options
 * that Prism.dump_options packed and answers the bytes that
 * Prism::Serialize (lib/prism/serialize.rb of the prism gem) reads, as
 * the FFI backend of the prism gem does.
 *
 * Prism takes its memory from global_mrb (see prism_xallocator.h of
 * mruby-compiler), which the front-end sets to the state that runs this.
 */

#include <mruby.h>
#include <mruby/array.h>
#include <mruby/string.h>
#include <mruby/internal.h>
#include <mruby/presym.h>

#include "prism/buffer.h"
#include "prism/serialize.h"
#include "prism/version.h"

#if defined(PRISM_EXCLUDE_SERIALIZATION)
#error "picoruby-prism needs the serialization API of Prism: define MRC_PRISM_SERIALIZATION in the build"
#endif

typedef void (*serialize_fn)(pm_buffer_t *buffer, const uint8_t *source, size_t size, const char *data);

static pm_buffer_t *
buffer_new(mrb_state *mrb)
{
  pm_buffer_t *buffer = pm_buffer_new();
  if (buffer == NULL) mrb_raise(mrb, E_RUNTIME_ERROR, "Prism could not allocate a buffer");
  return buffer;
}

/* The buffer as a binary String, as Prism::Serialize requires. The
 * buffer is freed. */
static mrb_value
buffer_to_str(mrb_state *mrb, pm_buffer_t *buffer)
{
  mrb_value str = mrb_str_new(mrb, pm_buffer_value(buffer), (mrb_int)pm_buffer_length(buffer));
  pm_buffer_free(buffer);
  RSTR_ENCODING_SET(mrb_str_ptr(str), MRB_STR_ENCODING_BINARY);
  return str;
}

static mrb_value
serialize(mrb_state *mrb, serialize_fn fn)
{
  const char *source, *options;
  mrb_int source_len, options_len;
  mrb_get_args(mrb, "ss", &source, &source_len, &options, &options_len);
  (void)options_len;
  pm_buffer_t *buffer = buffer_new(mrb);
  fn(buffer, (const uint8_t *)source, (size_t)source_len, options);
  return buffer_to_str(mrb, buffer);
}

/* LibRubyParser.parse(source, options) -> String */
static mrb_value
lib_parse(mrb_state *mrb, mrb_value self)
{
  return serialize(mrb, pm_serialize_parse);
}

/* LibRubyParser.lex(source, options) -> String */
static mrb_value
lib_lex(mrb_state *mrb, mrb_value self)
{
  return serialize(mrb, pm_serialize_lex);
}

/* LibRubyParser.parse_lex(source, options) -> String */
static mrb_value
lib_parse_lex(mrb_state *mrb, mrb_value self)
{
  return serialize(mrb, pm_serialize_parse_lex);
}

/* LibRubyParser.parse_comments(source, options) -> String */
static mrb_value
lib_parse_comments(mrb_state *mrb, mrb_value self)
{
  return serialize(mrb, pm_serialize_parse_comments);
}

/* LibRubyParser.parse_success?(source, options) -> true or false */
static mrb_value
lib_parse_success_p(mrb_state *mrb, mrb_value self)
{
  const char *source, *options;
  mrb_int source_len, options_len;
  mrb_get_args(mrb, "ss", &source, &source_len, &options, &options_len);
  (void)options_len;
  return mrb_bool_value(pm_serialize_parse_success_p((const uint8_t *)source, (size_t)source_len, options));
}

/*
 * LibRubyParser.parse_errors_format(source, options, format_type)
 *   -> [level, String]
 * The level is -1 when the source has no error, else 0 (syntax),
 * 1 (argument) or 2 (load). The String is the encoding name, "\0" and
 * the message.
 */
static mrb_value
lib_parse_errors_format(mrb_state *mrb, mrb_value self)
{
  const char *source, *options;
  mrb_int source_len, options_len, format_type;
  mrb_get_args(mrb, "ssi", &source, &source_len, &options, &options_len, &format_type);
  (void)options_len;
  pm_buffer_t *buffer = buffer_new(mrb);
  int8_t level = pm_serialize_parse_errors_format(buffer, (const uint8_t *)source, (size_t)source_len, options, (pm_errors_format_type_t)format_type);
  mrb_value str = buffer_to_str(mrb, buffer);
  return mrb_assoc_new(mrb, mrb_fixnum_value(level), str);
}

void
mrb_picoruby_prism_gem_init(mrb_state *mrb)
{
  struct RClass *module_Prism = mrb_define_module_id(mrb, MRB_SYM(Prism));
  /* As the FFI backend of the prism gem: the version of the C library */
  mrb_define_const_id(mrb, module_Prism, MRB_SYM(VERSION), mrb_obj_freeze(mrb, mrb_str_new_lit(mrb, PRISM_VERSION)));
  struct RClass *module_Lib = mrb_define_module_under_id(mrb, module_Prism, MRB_SYM(LibRubyParser));
  mrb_define_class_method_id(mrb, module_Lib, MRB_SYM(parse), lib_parse, MRB_ARGS_REQ(2));
  mrb_define_class_method_id(mrb, module_Lib, MRB_SYM(lex), lib_lex, MRB_ARGS_REQ(2));
  mrb_define_class_method_id(mrb, module_Lib, MRB_SYM(parse_lex), lib_parse_lex, MRB_ARGS_REQ(2));
  mrb_define_class_method_id(mrb, module_Lib, MRB_SYM(parse_comments), lib_parse_comments, MRB_ARGS_REQ(2));
  mrb_define_class_method_id(mrb, module_Lib, MRB_SYM_Q(parse_success), lib_parse_success_p, MRB_ARGS_REQ(2));
  mrb_define_class_method_id(mrb, module_Lib, MRB_SYM(parse_errors_format), lib_parse_errors_format, MRB_ARGS_REQ(3));
}

void
mrb_picoruby_prism_gem_final(mrb_state *mrb)
{
}
