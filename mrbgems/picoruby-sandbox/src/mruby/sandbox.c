#include <errno.h>
#include <stdlib.h>
#include <mruby.h>
#include <mruby/presym.h>
#include <mruby/class.h>
#include <mruby/data.h>
#include <mruby/string.h>
#include <mruby/variable.h>
#include <mruby/proc.h>
#include <mruby/internal.h> /* mrb_exec_irep */
#include "picoruby/nocopy.h"
// #include <mruby/debug.h>

void mrc_resolve_intern(mrc_ccontext *cc, mrc_irep *irep);
mrb_value mrc_create_task(mrc_ccontext *cc, mrc_irep *irep, mrb_value name, mrb_value priority, mrb_value top_self);

// Workaround for picoruby.h defines MRUBY_IREP_H
void mrb_irep_incref(mrb_state *, struct mrb_irep *);
void mrb_irep_decref(mrb_state *, struct mrb_irep *);
void mrb_irep_cutref(mrb_state *, struct mrb_irep *);

/* Counterpart of the allocation in mrb_sandbox_result(): everything in
   ss->options is on the mrb heap. */
static void
free_options(mrb_state *mrb, SandboxState *ss)
{
  pm_options_t *options = ss->options;
  if (!options) return;
  for (size_t s = 0; s < options->scopes_count; s++) {
    pm_options_scope_t *scope = &options->scopes[s];
    for (size_t l = 0; l < scope->locals_count; l++) {
      mrb_free(mrb, (void *)scope->locals[l].source);
    }
    mrb_free(mrb, scope->locals);
  }
  mrb_free(mrb, options->scopes);
  mrb_free(mrb, options);
  ss->options = NULL;
}

static void
mrb_sandbox_state_free(mrb_state *mrb, void *ptr) {
  SandboxState *ss = (SandboxState *)ptr;
  if (!mrb_nil_p(ss->task)) {
    mrb_gc_unregister(mrb, ss->task);
  }
  /* Drop the sandbox's counted reference; procs created from this irep
     hold their own refs and the irep is freed when the last one dies. */
  if (ss->irep) mrb_irep_decref(mrb, (struct mrb_irep *)ss->irep);
  free_ccontext(ss);
  free_options(mrb, ss);
  mrb_free(mrb, ss);
}
struct mrb_data_type mrb_sandbox_state_type = {
  "SandboxState", mrb_sandbox_state_free
};

#define SS() \
  SandboxState *ss = (SandboxState *)mrb_data_get_ptr(mrb, self, &mrb_sandbox_state_type)

/* Keeps a proc of the compiled irep in a hidden instance variable until the
   next compile. Symbol GC finds the symbols of an irep only through the procs
   that hold it, and between Sandbox#compile and Sandbox#execute (or #run_inline)
   only ss->irep does: Ruby code run in between could start symbol GC, which
   would free the names the irep uses. */
static void
sandbox_hold_irep(mrb_state *mrb, mrb_value self, SandboxState *ss)
{
  mrb_value proc = mrb_nil_value();
  if (ss->irep) {
    proc = mrb_obj_value(mrb_proc_new(mrb, (const mrb_irep *)ss->irep));
  }
  mrb_iv_set(mrb, self, MRB_SYM(__irep_proc__), proc);
}

static mrb_value
mrb_sandbox_initialize(mrb_state *mrb, mrb_value self)
{
  SandboxState *ss = (SandboxState *)mrb_malloc(mrb, sizeof(SandboxState));
  memset(ss, 0, sizeof(SandboxState));
  DATA_PTR(self) = ss;
  DATA_TYPE(self) = &mrb_sandbox_state_type;

  ss->cc = mrc_ccontext_new(mrb);

  const uint8_t *script = (const uint8_t *)"Task.current.suspend";
  size_t size = strlen((const char *)script);
  ss->irep = mrc_load_string_cxt(ss->cc, (const uint8_t **)&script, size);

  mrb_value name = mrb_nil_value();
  mrb_get_args(mrb, "|S", &name);
  if (mrb_nil_p(name)) {
    name = mrb_str_new_cstr(mrb, "sandbox");
  }
  mrb_iv_set(mrb, self, MRB_IVSYM(name), name);

  mrb_value task = mrc_create_task(ss->cc, ss->irep, name, mrb_nil_value(), mrb_obj_value(mrb->object_class));
  /* mrc_create_task() has interned the irep's symbols: nothing reads the
     compile context any more. Free it now rather than at the next compile
     or when the Sandbox is collected. */
  free_ccontext(ss);

  mrb_gc_register(mrb, task);
  ss->task = task;

  return self;
}

static mrb_bool
sandbox_compile_sub(mrb_state *mrb, SandboxState *ss, const uint8_t *script, const size_t size, mrb_value remove_lv, const char *filename)
{
  free_ccontext(ss);
  init_options(ss->options);
  ss->cc = mrc_ccontext_new(mrb);
  if (filename) mrc_ccontext_filename(ss->cc, filename);
  ss->cc->options = ss->options;
  /* Drop our ref to the previous irep (procs keep it alive if needed).
     The compiler returns the new irep with refcnt=1 which becomes the
     sandbox's reference — do NOT incref again or it leaks forever. */
  if (ss->irep) mrb_irep_decref(mrb, (struct mrb_irep *)ss->irep);
  ss->irep = mrc_load_string_cxt(ss->cc, (const uint8_t **)&script, size);
  if (ss->irep && mrb_test(remove_lv)) mrc_irep_remove_lv(ss->cc, ss->irep);
  /* Resolve symbols NOW, while `script` is still alive: the compiler's
     constant pool points into the script buffer, and by execute time the
     GC may have freed it (the script is a Ruby string owned by the
     caller). Deferring mrc_resolve_intern() to Sandbox#execute reads
     freed memory. */
  if (ss->irep) mrc_resolve_intern(ss->cc, ss->irep);
  ss->options = ss->cc->options;
  ss->cc->options = NULL;
  /* Nothing reads the compile context after this point: the symbols are
     interned, the options are back in the sandbox and a failed compile
     reports nothing from the diagnostics. Free it now; kept until the
     next compile or the GC, it holds the parser's arena (the whole parse
     tree) and constant pool for as long as the Sandbox lives. */
  free_ccontext(ss);
  if (!ss->irep) {
    return FALSE;
  }
//  mrb_debug_info_alloc(mrb, ss->irep);
  return TRUE;
}

static mrb_value
mrb_sandbox_compile(mrb_state *mrb, mrb_value self)
{
  SS();
  mrb_value script_val;

  uint32_t kw_num = 2;
  uint32_t kw_required = 0;
  mrb_sym kw_names[] = { MRB_SYM(remove_lv), MRB_SYM(filename) };
  mrb_value kw_values[kw_num];
  mrb_kwargs kwargs = { kw_num, kw_required, kw_names, kw_values, NULL };

  mrb_get_args(mrb, "S:", &script_val, &kwargs);
  const char *script = RSTRING_PTR(script_val);
  mrb_int script_len = RSTRING_LEN(script_val);
  if (mrb_undef_p(kw_values[0])) { kw_values[0] = mrb_false_value(); }

  const char *filename = NULL;
  if (!mrb_undef_p(kw_values[1]) && !mrb_nil_p(kw_values[1])) {
    filename = mrb_string_cstr(mrb, kw_values[1]);
    if (strlen(filename) >= UINT16_MAX) {
      mrb_raise(mrb, E_ARGUMENT_ERROR, "filename too long");
    }
  }

  mrb_bool ok = sandbox_compile_sub(mrb, ss, (const uint8_t *)script, (const size_t)script_len, kw_values[0], filename);
  sandbox_hold_irep(mrb, self, ss);
  return mrb_bool_value(ok);
}

static mrb_value
mrb_sandbox_compile_from_memory(mrb_state *mrb, mrb_value self)
{
  SS();
  mrb_int address;
  mrb_int size;

  uint32_t kw_num = 1;
  uint32_t kw_required = 0;
  mrb_sym kw_names[] = { MRB_SYM(remove_lv) };
  mrb_value kw_values[kw_num];
  mrb_kwargs kwargs = { kw_num, kw_required, kw_names, kw_values, NULL };

  mrb_get_args(mrb, "ii:", &address, &size, &kwargs);
  if (size <= 0) {
    mrb_raisef(mrb, E_ARGUMENT_ERROR, "invalid size: %S", mrb_int_value(mrb, size));
  }
  if (address <= 0) {
    mrb_raisef(mrb, E_ARGUMENT_ERROR, "invalid address: %S", mrb_int_value(mrb, address));
  }
  if (mrb_undef_p(kw_values[0])) { kw_values[0] = mrb_false_value(); }

  mrb_bool ok = sandbox_compile_sub(mrb, ss, (const uint8_t *)(uintptr_t)address, size, kw_values[0], NULL);
  sandbox_hold_irep(mrb, self, ss);
  if (!ok) {
    mrb_raise(mrb, E_RUNTIME_ERROR, "failed to compile script");
  }
  return mrb_true_value();
}

static mrb_value
mrb_sandbox_resume(mrb_state *mrb, mrb_value self)
{
  SS();
  mrb_resume_task(mrb, ss->task);
  return mrb_true_value();
}

static mrb_value
mrb_sandbox_execute(mrb_state *mrb, mrb_value self)
{
  SS();
  /* Symbols were already resolved at compile time (sandbox_compile_sub);
     resolving again would misread mrb_syms as constant-pool ids. */
  struct RProc *proc = mrb_proc_new(mrb, (const mrb_irep *)ss->irep);
  proc->e.target_class = mrb->object_class;
  mrb_task_reset_context(mrb, ss->task);
  mrb_task_proc_set(mrb, ss->task, proc);

  mrb_resume_task(mrb, ss->task);
  return mrb_true_value();
}

static mrb_value
mrb_sandbox_state(mrb_state *mrb, mrb_value self)
{
  SS();
  return mrb_task_status(mrb, ss->task);
}

/* The local variable names of the last run, handed to the next compile so
   that an irb line sees the locals of the lines before it. */
static mrb_value
mrb_sandbox_result(mrb_state *mrb, mrb_value self)
{
  SS();

  /* Built on the mrb heap and freed by free_options(), not through
     pm_options_scopes_init() and pm_options_cleanup(): these options outlive
     the compiler context (the next compile reads them, after the previous
     context is gone), so they are the sandbox's own. */
  pm_options_t *options = (pm_options_t *)mrb_calloc(mrb, 1, sizeof(pm_options_t));
  options->scopes_count = 1;
  options->scopes = (pm_options_scope_t *)mrb_calloc(mrb, 1, sizeof(pm_options_scope_t));
  pm_options_scope_t *scope = &options->scopes[0];
  const struct mrc_irep *ir = ss->irep;
  size_t nlocals = ir->nlocals - 1; // exclude self
  scope->locals_count = nlocals;
  scope->locals = (pm_string_t *)mrb_calloc(mrb, nlocals ? nlocals : 1, sizeof(pm_string_t));
  scope->forwarding = PM_OPTIONS_SCOPE_FORWARDING_NONE;
  const mrc_sym *v = ir->lv;
  if (v) {
    for (size_t j = 0; j < nlocals; j++, v++) {
      const char *name = mrb_sym_name(mrb, *v);
      size_t len = strlen(name);
      /* Always a copy: mrb_sym_name() may answer from mrb->symbuf, which
         the next call overwrites. */
      char *copy = (char *)mrb_malloc(mrb, len + 1);
      memcpy(copy, name, len + 1);
      pm_string_init(&scope->locals[j], (const uint8_t *)copy, len);
    }
  }
  free_options(mrb, ss);
  ss->options = options;

  return mrb_task_value(mrb, ss->task);
}

static mrb_value
mrb_sandbox_error(mrb_state *mrb, mrb_value self)
{
  SS();
  mrb_value value = mrb_task_value(mrb, ss->task);
  if (mrb_obj_is_kind_of(mrb, value, mrb->eException_class)) {
    return value;
  }
  else {
    return mrb_nil_value();
  }
}

static mrb_value
mrb_sandbox_stop(mrb_state *mrb, mrb_value self)
{
  SS();
  return mrb_bool_value(mrb_stop_task(mrb, ss->task));
}

static mrb_value
mrb_sandbox_suspend(mrb_state *mrb, mrb_value self)
{
  SS();
  mrb_suspend_task(mrb, ss->task);
  return mrb_nil_value();
}

static mrb_value
mrb_sandbox_free_parser(mrb_state *mrb, mrb_value self)
{
  mrb_notimplement(mrb);
  return mrb_nil_value();
}

static mrb_bool
sandbox_exec_vm_code_sub(mrb_state *mrb, SandboxState *ss)
{
  struct RProc *proc = mrb_proc_new(mrb, (const mrb_irep *)ss->irep);
  proc->e.target_class = mrb->object_class;
  proc->c = NULL;
  mrb_task_init_context(mrb, ss->task, proc);
  mrb_resume_task(mrb, ss->task);
  return TRUE;
}

// created in mruby/src/load.c
mrb_irep *mrb_read_irep(mrb_state *mrb, const uint8_t *bin);

static void
sandbox_read_mrb(mrb_state *mrb, SandboxState *ss, mrb_value vm_code)
{
  const uint8_t *code = (const uint8_t *)RSTRING_PTR(vm_code);
  /* mrc_irep_free() would destroy the irep even while live procs still
     reference it (use-after-free in the GC sweep); drop our ref instead. */
  if (ss->irep) mrb_irep_decref(mrb, (struct mrb_irep *)ss->irep);
  ss->irep = (mrc_irep *)mrb_read_irep(mrb, code);
}

static mrb_value
mrb_sandbox_exec_vm_code(mrb_state *mrb, mrb_value self)
{
  SS();
  mrb_value vm_code;
  mrb_get_args(mrb, "S", &vm_code);
  sandbox_read_mrb(mrb, ss, vm_code);
  if (sandbox_exec_vm_code_sub(mrb, ss)) {
    return mrb_true_value();
  } else {
    return mrb_false_value();
  }
}

static mrb_value
mrb_sandbox_exec_vm_code_from_memory(mrb_state *mrb, mrb_value self)
{
  SS();
  mrb_int address;
  mrb_get_args(mrb, "i", &address);
  if (ss->irep) mrb_irep_decref(mrb, (struct mrb_irep *)ss->irep);
  ss->irep = (mrc_irep *)mrb_read_irep(mrb, (const uint8_t *)(uintptr_t)address);
  if (sandbox_exec_vm_code_sub(mrb, ss)) {
    return mrb_true_value();
  } else {
    return mrb_false_value();
  }
}

/* Only reads the bytecode into the sandbox, for run_inline. */
static mrb_value
mrb_sandbox_load_mrb(mrb_state *mrb, mrb_value self)
{
  SS();
  mrb_value vm_code;
  mrb_get_args(mrb, "S", &vm_code);
  sandbox_read_mrb(mrb, ss, vm_code);
  sandbox_hold_irep(mrb, self, ss);
  return mrb_bool_value(ss->irep != NULL);
}

/* Runs the compiled code on the caller's task instead of the sandbox task,
   the way Kernel#eval runs a string: the caller's C frame is replaced by
   the code's frame (mrb_exec_irep), so nothing waits on a task switch.

   The sandbox task cannot serve a caller that the VM reached through a C
   function, e.g. a `require` written in `const_missing`, `inherited`,
   `included`, `method_added` or a sort block. The scheduler defers every
   task switch while such a C frame is on the stack (see
   task_across_c_boundary in vm.c), so the sandbox task never runs and
   Sandbox#wait polls forever. Kernel#require and Kernel#load use this
   entry point for that reason; it also hands an exception raised by the
   file straight to the caller, as CRuby does.

   Like a file run by `ruby`, the code sees the top self as `self`, defines
   methods on Object and answers nil to __method__. */
static mrb_value
mrb_sandbox_run_inline(mrb_state *mrb, mrb_value self)
{
  SS();
  if (!ss->irep) {
    mrb_raise(mrb, E_RUNTIME_ERROR, "no code to run");
  }
  struct RProc *proc = mrb_proc_new(mrb, (const mrb_irep *)ss->irep);
  proc->e.target_class = mrb->object_class;
  mrb_callinfo *ci = mrb->c->ci;
  /* no argument and no block for the code (see eval_irep in mruby-eval) */
  ci->n = 0;
  ci->kw = FALSE;
  ci->stack[1] = mrb_nil_value();
  ci->mid = 0;
  mrb_vm_ci_target_class_set(ci, mrb->object_class);
  return mrb_exec_irep(mrb, mrb_top_self(mrb), proc);
}

static mrb_value
mrb_sandbox_terminate(mrb_state *mrb, mrb_value self)
{
  SS();
  mrb_terminate_task(mrb, ss->task);
  return mrb_nil_value();
}

static mrb_value
mrb_sandbox_close(mrb_state *mrb, mrb_value self)
{
  SandboxState *ss = (SandboxState *)mrb_data_get_ptr(mrb, self, &mrb_sandbox_state_type);
  if (mrb_nil_p(ss->task)) {
    return mrb_nil_value();
  }

  mrb_value task = ss->task;
  mrb_close_task(mrb, task);
  mrb_gc_unregister(mrb, task);
  ss->task = mrb_nil_value();
  return mrb_nil_value();
}


void
mrb_picoruby_sandbox_gem_init(mrb_state *mrb)
{
  struct RClass *class_Sandbox = mrb_define_class_id(mrb, MRB_SYM(Sandbox), mrb->object_class);

  MRB_SET_INSTANCE_TT(class_Sandbox, MRB_TT_CDATA);
  /* a copy would share the task and its code */
  picorb_define_nocopy(mrb, class_Sandbox);

  mrb_define_method_id(mrb, class_Sandbox, MRB_SYM(initialize), mrb_sandbox_initialize, MRB_ARGS_OPT(1));
  mrb_define_method_id(mrb, class_Sandbox, MRB_SYM(compile), mrb_sandbox_compile, MRB_ARGS_REQ(1)|MRB_ARGS_KEY(2,0));
  mrb_define_method_id(mrb, class_Sandbox, MRB_SYM(compile_from_memory), mrb_sandbox_compile_from_memory, MRB_ARGS_REQ(2)|MRB_ARGS_KEY(1,1));
  mrb_define_method_id(mrb, class_Sandbox, MRB_SYM(resume_task), mrb_sandbox_resume, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Sandbox, MRB_SYM(execute), mrb_sandbox_execute, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Sandbox, MRB_SYM(state), mrb_sandbox_state, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Sandbox, MRB_SYM(result), mrb_sandbox_result, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Sandbox, MRB_SYM(error), mrb_sandbox_error, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Sandbox, MRB_SYM(stop), mrb_sandbox_stop, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Sandbox, MRB_SYM(suspend_task), mrb_sandbox_suspend, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Sandbox, MRB_SYM(free_parser), mrb_sandbox_free_parser, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Sandbox, MRB_SYM(exec_mrb), mrb_sandbox_exec_vm_code, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, class_Sandbox, MRB_SYM(exec_mrb_from_memory), mrb_sandbox_exec_vm_code_from_memory, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, class_Sandbox, MRB_SYM(load_mrb), mrb_sandbox_load_mrb, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, class_Sandbox, MRB_SYM(run_inline), mrb_sandbox_run_inline, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Sandbox, MRB_SYM(terminate), mrb_sandbox_terminate, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Sandbox, MRB_SYM(close), mrb_sandbox_close, MRB_ARGS_NONE());
}

void
mrb_picoruby_sandbox_gem_final(mrb_state* mrb)
{
}
