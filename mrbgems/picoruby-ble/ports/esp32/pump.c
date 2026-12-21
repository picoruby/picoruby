#include <stddef.h>
#include "nimble_owner.h"
#include "../../../picoruby-machine/include/hal.h"

#if defined(PICORB_VM_MRUBY)
#include "mruby/error.h"

extern mrb_state *global_mrb;

static mrb_value
pump_body(mrb_state *mrb, void *ud)
{
  (void)mrb;
  (void)ud;
  picoruby_nimble_pump();
  return mrb_nil_value();
}

static void
pump_service(mrb_state *mrb, void *ud)
{
  (void)ud;
  mrb_bool error = FALSE;
  int ai = mrb_gc_arena_save(mrb);
  mrb_protect_error(mrb, pump_body, NULL, &error);
  mrb_gc_arena_restore(mrb, ai);
}

void
picoruby_nimble_attach_vm(void)
{
  picorb_scheduler_service_add(global_mrb, pump_service, NULL);
}

#elif defined(PICORB_VM_MRUBYC)

static void
pump_service(void *ud)
{
  (void)ud;
  picoruby_nimble_pump();
}

void
picoruby_nimble_attach_vm(void)
{
  picorb_scheduler_service_add(pump_service, NULL);
}

#endif
