#include <mrubyc.h>

/* StringScanner.__bindex(str, pattern, byte_pos) -> Integer or nil */
static void
c_strscan_bindex(mrbc_vm *vm, mrbc_value v[], int argc)
{
  if (argc < 3 || v[1].tt != MRBC_TT_STRING || v[2].tt != MRBC_TT_STRING || v[3].tt != MRBC_TT_INTEGER) {
    mrbc_raise(vm, MRBC_CLASS(TypeError), "__bindex wants two Strings and an Integer");
    return;
  }
  mrbc_int_t pos = v[3].i;
  if (pos < 0) { SET_NIL_RETURN(); return; }
  long i = strscan_bindex((const char *)mrbc_string_cstr(&v[1]), (size_t)mrbc_string_size(&v[1]),
                          (const char *)mrbc_string_cstr(&v[2]), (size_t)mrbc_string_size(&v[2]),
                          (size_t)pos);
  if (i < 0) { SET_NIL_RETURN(); return; }
  SET_INT_RETURN(i);
}

void
mrbc_strscan_init(mrbc_vm *vm)
{
  mrbc_class *class_StringScanner = mrbc_define_class(vm, "StringScanner", mrbc_class_object);
  mrbc_define_method(vm, class_StringScanner, "__bindex", c_strscan_bindex);
}
