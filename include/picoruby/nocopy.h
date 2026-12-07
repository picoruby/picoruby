#ifndef PICORUBY_NOCOPY_H
#define PICORUBY_NOCOPY_H

/*
 * picorb_define_nocopy(vm, cls): dup and clone of an instance of cls
 * raise TypeError ("can't copy ...").
 *
 * Use it for a class that keeps its state in C and cannot give a copy
 * a state of its own: a file, a socket, a peripheral, or a context of
 * a library with no clone. Without it, a copy has no C data:
 *
 * - The mruby VM makes the copy with no data and calls initialize_copy.
 *   picorb_define_nocopy defines initialize_copy to raise.
 * - Object#dup of mruby/c makes the copy with a data area of size 0,
 *   and the destructor and the methods read past it. mruby/c calls no
 *   initialize_copy and has no clone, so picorb_define_nocopy defines
 *   dup to raise. dup of the class itself still gives the class.
 */

#if defined(PICORB_VM_MRUBY)

#include <mruby.h>
#include <mruby/class.h>

static inline mrb_value
picorb_nocopy_initialize_copy(mrb_state *mrb, mrb_value self)
{
  mrb_raisef(mrb, E_TYPE_ERROR, "can't copy %C", mrb_obj_class(mrb, self));
  return self;  /* not reached */
}

static inline void
picorb_define_nocopy(mrb_state *mrb, struct RClass *cls)
{
  mrb_define_private_method_id(mrb, cls, mrb_intern_lit(mrb, "initialize_copy"),
                               picorb_nocopy_initialize_copy, MRB_ARGS_REQ(1));
}

#elif defined(PICORB_VM_MRUBYC)

#include <mrubyc.h>

/* The name of a class into buf, "Outer::Inner" for a nested class, as
 * Object#inspect of mruby/c gives it; the length */
static inline int
picorb_nocopy_class_name(char *buf, int bufsiz, mrbc_sym sym_id)
{
  if (!mrbc_is_nested_symid(sym_id)) {
    return mrbc_strcpy(buf, bufsiz, mrbc_symid_to_str(sym_id));
  }
  mrbc_sym id1, id2;
  mrbc_separate_nested_symid(sym_id, &id1, &id2);
  int n = picorb_nocopy_class_name(buf, bufsiz, id1);
  n += mrbc_strcpy(buf + n, bufsiz - n, "::");
  n += picorb_nocopy_class_name(buf + n, bufsiz - n, id2);
  return n;
}

static inline void
picorb_nocopy_dup(mrbc_vm *vm, mrbc_value v[], int argc)
{
  (void)argc;
  if (v[0].tt != MRBC_TT_OBJECT) return;  /* the class: Object#dup leaves it */
  char name[64];
  picorb_nocopy_class_name(name, sizeof(name), v[0].instance->cls->sym_id);
  mrbc_raisef(vm, MRBC_CLASS(TypeError), "can't copy %s", name);
}

static inline void
picorb_define_nocopy(mrbc_vm *vm, mrbc_class *cls)
{
  mrbc_define_method(vm, cls, "dup", picorb_nocopy_dup);
}

#endif

#endif /* PICORUBY_NOCOPY_H */
