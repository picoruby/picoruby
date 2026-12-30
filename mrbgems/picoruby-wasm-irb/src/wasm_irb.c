/*
 * wasm_irb.c -- picoruby-wasm-irb: WasmIRB.waitable?, whether the running
 * code can wait for the keys of an IRB session.
 *
 * The session waits for a key with sleep_ms, which parks the task. Three
 * places cannot park it:
 *   - the root context, which is no task
 *   - a block that a C method calls (Array#sort { }): sleep_ms blocks the
 *     whole VM there, and the page stops
 *   - a synchronous execution (a listener with sync: true): sleep_ms
 *     raises there
 */
#include <mruby.h>
#include <mruby/internal.h>

static mrb_value
mrb_wasm_irb_s_waitable_p(mrb_state *mrb, mrb_value self)
{
  (void)self;
  if (mrb->c == mrb->root_c) return mrb_false_value();
  if (0 < mrb->task.scheduler_lock) return mrb_false_value();
  if (mrb_task_across_c_boundary(mrb)) return mrb_false_value();
  return mrb_true_value();
}

void
mrb_picoruby_wasm_irb_gem_init(mrb_state *mrb)
{
  struct RClass *module = mrb_define_module(mrb, "WasmIRB");
  mrb_define_module_function(mrb, module, "waitable?", mrb_wasm_irb_s_waitable_p, MRB_ARGS_NONE());
}

void
mrb_picoruby_wasm_irb_gem_final(mrb_state *mrb)
{
  (void)mrb;
}
