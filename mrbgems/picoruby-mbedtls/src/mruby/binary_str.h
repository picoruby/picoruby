#ifndef PICORUBY_MBEDTLS_BINARY_STR_H_
#define PICORUBY_MBEDTLS_BINARY_STR_H_

#include "mruby.h"
#include "mruby/string.h"
#include "mruby/internal.h"

/* A String of bytes, ASCII-8BIT as in CRuby: an index into a digest or a
 * ciphertext counts bytes, not the UTF-8 characters they might form */
static inline mrb_value
mbedtls_binary_str(mrb_state *mrb, const unsigned char *bytes, size_t len)
{
  mrb_value str = mrb_str_new(mrb, (const char *)bytes, (mrb_int)len);
  RSTR_ENCODING_SET(mrb_str_ptr(str), MRB_STR_ENCODING_BINARY);
  return str;
}

#endif /* PICORUBY_MBEDTLS_BINARY_STR_H_ */
