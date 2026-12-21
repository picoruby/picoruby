#include <mrubyc.h>
#include <opcode.h>
#include "picoruby/debug.h"
#include "picoruby/nocopy.h"

#define SS() \
  SandboxState *ss = (SandboxState *)v->instance->data

/*
 * With flag_permanence, OP_RETURN at the top level takes a reference to the
 * value it returns so that Sandbox#result can read it, and nothing gives it
 * back. Each line would pin its result: a String, or the exception of a
 * line that failed. Give the reference back once the next run replaces the
 * previous one. The task stopped on OP_RETURN, so vm->inst is just past it
 * and still inside the previous code.
 */
static void
sandbox_drop_return_ref(mrbc_vm *vm)
{
  if (vm->flag_stop && vm->callinfo_tail == NULL && vm->inst[-2] == OP_RETURN) {
    mrbc_decref(&vm->regs[vm->inst[-1]]);
  }
}

/*
 * Every line of irb is a compile and a load into the same VM, and neither
 * gave anything back, so a session ran out of heap after some dozens of
 * lines.
 *
 * What the previous load left is released once the new one has replaced
 * it. The irep's instructions point into the dumped code, so the two go
 * together. An irep with children keeps both: a method, a block or a class
 * body can outlive the line that defined it. One without children cannot.
 * Symbol names are safe too, because flag_permanence copies them when they
 * are loaded. OP_SYMBOL is the exception, as it registers a name straight
 * from the pool, but the compiler only emits it for a form Prism folds.
 *
 * Not released: the symbol copies themselves, which mrbc_raw_alloc_no_free
 * makes for good, so a line still costs a few bytes for each symbol.
 *
 * code is NULL when the irep was loaded from code that is not the
 * sandbox's own: the caller's code of exec_mrb, or the start-up code of
 * the task. The irep is a separate block and is released all the same.
 */
static void
sandbox_release_loaded(SandboxState *ss, mrbc_irep *irep, uint8_t *code)
{
  if (!irep || irep->rlen != 0) {
    return;
  }
  mrbc_irep_free(irep);
  /* A second load of the same code still runs in it. */
  if (code && code != ss->loaded_code) {
    mrc_free(ss->cc, code);
  }
}

/*
 * The options of the last compile carry the names of the local variables
 * to the next compile. They outlive the compiler context, so the context
 * does not free them.
 */
static void
sandbox_free_options(SandboxState *ss)
{
  pm_options_t *options = ss->options;
  if (!options) {
    return;
  }
  for (size_t s = 0; s < options->scopes_count; s++) {
    pm_options_scope_t *scope = &options->scopes[s];
    for (size_t l = 0; l < scope->locals_count; l++) {
      mrc_free(ss->cc, (void *)scope->locals[l].source);
    }
  }
  pm_options_cleanup(options);
  mrc_free(ss->cc, options);
  ss->options = NULL;
}

/*
 * Forget ss->vm_code. Code that the compiler made and that was never
 * loaded has no user, so it is freed. Loaded code is left to
 * sandbox_release_loaded(), and code from exec_mrb belongs to the caller.
 */
static void
sandbox_discard_code(SandboxState *ss)
{
  if (ss->code_owned && ss->vm_code && ss->vm_code != ss->loaded_code) {
    mrc_free(ss->cc, ss->vm_code);
  }
  ss->vm_code = NULL;
  ss->code_owned = false;
}

static void
sandbox_release_task(SandboxState *ss)
{
  if (!ss->tcb) {
    return;
  }
  mrbc_vm *sandbox_vm = (mrbc_vm *)&ss->tcb->vm;
  mrbc_irep *irep = sandbox_vm->top_irep;
  /* As in sandbox_release_loaded(): the code of an irep with children
   * stays. */
  uint8_t *code = (irep && irep->rlen == 0) ? ss->loaded_code : NULL;
  if (ss->loaded_code) {
    sandbox_drop_return_ref(sandbox_vm);
  }
//  mrc_irep_free(ss->cc, ss->irep); // Can't free code in ROM
  mrbc_vm_end(sandbox_vm);
  mrbc_terminate_task(ss->tcb);
  mrbc_delete_task(ss->tcb); /* mrbc_vm_close() frees the irep */
  mrbc_raw_free(ss->tcb);
  ss->tcb = NULL;
  /* The task is gone, so nothing runs in the last loaded code either. */
  sandbox_discard_code(ss);
  ss->loaded_code = NULL;
  mrc_free(ss->cc, code);
}

static void
mrbc_sandbox_free(mrbc_value *self)
{
  SandboxState *ss = (SandboxState *)self->instance->data;
  sandbox_release_task(ss);
  free_ccontext(ss);
  sandbox_free_options(ss);
}


static void
c_sandbox_state(mrbc_vm *vm, mrbc_value *v, int argc)
{
  SS();
  SET_RETURN(mrbc_symbol_new(vm,
    (ss->tcb->state == TASKSTATE_RUNNING)   ? "RUNNING"   :
    (ss->tcb->state == TASKSTATE_READY)     ? "READY"     :
    (ss->tcb->state == TASKSTATE_WAITING)   ? "WAITING"   :
    (ss->tcb->state == TASKSTATE_SUSPENDED) ? "SUSPENDED" :
    (ss->tcb->state == TASKSTATE_DORMANT)   ? "DORMANT"   :
                                               "UNKNOWN"));
}

static void
c_sandbox_error(mrbc_vm *vm, mrbc_value *v, int argc)
{
  SS();
  mrbc_vm *sandbox_vm = (mrbc_vm *)&ss->tcb->vm;
  if (sandbox_vm->exception.tt == MRBC_TT_NIL) {
    SET_NIL_RETURN();
  } else {
    /* Hand the VM's own reference over to the caller and detach the
     * exception from the VM.  Sandbox#error consumes the error: a second
     * call returns nil, and mrbc_vm_end no longer sees an exception that
     * the caller has already reported.  Leaving it attached made the
     * shell print the same exception twice, once from Sandbox#error and
     * once from mrbc_vm_end when the finished job was closed. */
    mrbc_value error = sandbox_vm->exception;
    sandbox_vm->exception = mrbc_nil_value();
    SET_RETURN(error);
  }
}

static void
c_sandbox_result(mrbc_vm *vm, mrbc_value *v, int argc)
{
  SS();
  mrbc_vm *sandbox_vm = (mrbc_vm *)&ss->tcb->vm;
  if (sandbox_vm->regs[ss->cc->scope_sp].tt == MRBC_TT_EMPTY) {
    /*
     * This bug was fixed in
     * https://github.com/picoruby/mruby-pico-compiler/commit/4f39ddc
     * but I leave this workaround in case of the bug is still there.
     */
    console_printf("Oops, return value is gone\n");
    SET_NIL_RETURN();
  } else {
    mrbc_value result = sandbox_vm->regs[ss->cc->scope_sp];
    mrbc_incref(&result);
    SET_RETURN(result);
  }
}

static void
c_sandbox_stop(mrbc_vm *vm, mrbc_value *v, int argc)
{
  SS();
  if (ss->tcb->state == TASKSTATE_DORMANT) {
    SET_FALSE_RETURN();
    return;
  }
  mrbc_terminate_task(ss->tcb);
  SET_TRUE_RETURN();
}

static void
c_sandbox_free_parser(mrbc_vm *vm, mrbc_value *v, int argc)
{
  SS();
  { /*
       Workaround but causes memory leak 😔
       To preserve symbol table
    */
    if (ss->vm_code) ss->vm_code = NULL;
  }
  free_ccontext(ss);
  SET_NIL_RETURN();
}

static void
c_sandbox_suspend(mrbc_vm *vm, mrbc_value *v, int argc)
{
  SS();
  mrbc_suspend_task(ss->tcb);
  SET_NIL_RETURN();
}

static void
sandbox_compile_sub(mrbc_vm *vm, mrbc_value *v, uint8_t *script, size_t size, const char *filename)
{
  SS();
  free_ccontext(ss);
  init_options(ss->options);
  ss->cc = mrc_ccontext_new(NULL);
  if (filename) mrc_ccontext_filename(ss->cc, filename);
  ss->cc->options = ss->options;
  ss->irep = mrc_load_string_cxt(ss->cc, (const uint8_t **)&script, size);
  if (ss->irep) mrc_irep_remove_lv(ss->cc, ss->irep);
  ss->options = ss->cc->options;
  ss->cc->options = NULL;
  if (!ss->irep) {
    free_ccontext(ss);
    SET_FALSE_RETURN();
  }
  else {
    size_t vm_code_size = 0;
    sandbox_discard_code(ss);
    int result = mrc_dump_irep(ss->cc, (const mrc_irep *)ss->irep, 0, &ss->vm_code, &vm_code_size);
    /* The dump is a copy. Nothing reads the compiler's irep after this. */
    mrc_irep_free(ss->cc, ss->irep);
    ss->irep = NULL;
    if (result != MRC_DUMP_OK) {
      mrbc_raise(vm, MRBC_CLASS(RuntimeError), "Dump failed");
      free_ccontext(ss);
      return;
    }
    ss->code_owned = true;
    SET_TRUE_RETURN();
  }
}

static void
c_sandbox_compile(mrbc_vm *vm, mrbc_value *v, int argc)
{
  uint8_t *script = GET_STRING_ARG(1);
  size_t size = strlen((const char *)script);

  MRBC_KW_ARG(filename);
  const char *fn = NULL;
  if (MRBC_KW_ISVALID(filename)) {
    if (mrbc_type(filename) != MRBC_TT_STRING) {
      MRBC_KW_DELETE(filename);
      mrbc_raise(vm, MRBC_CLASS(TypeError), "filename must be String");
      return;
    }
    fn = (const char *)mrbc_string_cstr(&filename);
    if (strlen(fn) >= UINT16_MAX) {
      MRBC_KW_DELETE(filename);
      mrbc_raise(vm, MRBC_CLASS(ArgumentError), "filename too long");
      return;
    }
  }
  sandbox_compile_sub(vm, v, script, size, fn);
  MRBC_KW_DELETE(filename);
}

static void
c_sandbox_compile_from_memory(mrbc_vm *vm, mrbc_value *v, int argc)
{
  uint8_t *script = (uint8_t *)(intptr_t)GET_INT_ARG(1);
  size_t size = GET_INT_ARG(2);
  sandbox_compile_sub(vm, v, script, size, NULL);
}

static void
reset_vm(mrbc_vm *vm)
{
  vm->cur_irep        = vm->top_irep;
  vm->inst            = vm->cur_irep->inst;
  vm->cur_regs        = vm->regs;
  vm->target_class    = mrbc_class_object;
  vm->callinfo_tail   = NULL;
  vm->ret_blk         = NULL;
  /* An unread exception of the previous run is still referenced here. */
  mrbc_decref(&vm->exception);
  vm->exception       = mrbc_nil_value();
  vm->flag_preemption = 0;
  vm->flag_stop       = 0;
}

/*
 * Load ss->vm_code into the task, run it, and release what the previous
 * load left.
 */
static bool
sandbox_load(SandboxState *ss)
{
  mrbc_vm *sandbox_vm = (mrbc_vm *)&ss->tcb->vm;
  mrbc_irep *prev_irep = sandbox_vm->top_irep;
  uint8_t *prev_code = ss->loaded_code;
  if (mrbc_load_mrb(sandbox_vm, ss->vm_code) != 0) {
    /* The previous run stays in place. Keep its irep paired with
     * ss->loaded_code for the next load. */
    sandbox_vm->top_irep = prev_irep;
    return false;
  }
  /* Only now: after a failed load the next call comes here again for the
   * same run, and the reference must go back once. */
  if (prev_code) {
    sandbox_drop_return_ref(sandbox_vm);
  }
  reset_vm(sandbox_vm);
  ss->loaded_code = ss->code_owned ? ss->vm_code : NULL;
  sandbox_release_loaded(ss, prev_irep, prev_code);
  mrbc_resume_task(ss->tcb);
  return true;
}

static void
c_sandbox_exec_mrb(mrbc_vm *vm, mrbc_value *v, int argc)
{
  SS();
  if (ss->irep && ss->cc) {
    D("Warning: leaking irep");
    mrc_irep_free(ss->cc, ss->irep);
    ss->irep = NULL;
  }
  sandbox_discard_code(ss);
  ss->vm_code = GET_STRING_ARG(1); /* the caller owns this code */
  if (sandbox_load(ss)) {
    SET_TRUE_RETURN();
  } else {
    SET_FALSE_RETURN();
  }
}

static void
c_sandbox_exec_mrb_from_memory(mrbc_vm *vm, mrbc_value *v, int argc)
{
  SS();
  if (ss->irep && ss->cc) {
    D("Warning: leaking irep");
    mrc_irep_free(ss->cc, ss->irep);
    ss->irep = NULL;
  }
  sandbox_discard_code(ss);
  ss->vm_code = (uint8_t *)(intptr_t)GET_INT_ARG(1); /* the caller owns this code */
  if (sandbox_load(ss)) {
    SET_TRUE_RETURN();
  } else {
    SET_FALSE_RETURN();
  }
}

static void
c_sandbox_resume(mrbc_vm *vm, mrbc_value *v, int argc)
{
  SS();
  mrbc_resume_task(ss->tcb);
  SET_TRUE_RETURN();
}

static void
c_sandbox_execute(mrbc_vm *vm, mrbc_value *v, int argc)
{
  SS();
  if (sandbox_load(ss)) {
    SET_TRUE_RETURN();
  } else {
    SET_FALSE_RETURN();
  }
}

static void
c_sandbox_new(mrbc_vm *vm, mrbc_value *v, int argc)
{
  static uint8_t *suspend_vm_code = NULL;
  mrbc_value sandbox = mrbc_instance_new(vm, v->cls, sizeof(SandboxState));
  SandboxState *ss = (SandboxState *)sandbox.instance->data;
  memset(ss, 0, sizeof(SandboxState));

  if (!suspend_vm_code) {
    ss->cc = mrc_ccontext_new(NULL);

    const uint8_t *script = (const uint8_t *)"Task.current.suspend";
    size_t size = strlen((const char *)script);
    ss->irep = mrc_load_string_cxt(ss->cc, (const uint8_t **)&script, size);
    uint8_t flags = 0;
    size_t vm_code_size = 0;
    int result = mrc_dump_irep(ss->cc, (const mrc_irep *)ss->irep, flags, &ss->vm_code, &vm_code_size);
    if (result != MRC_DUMP_OK) {
      free_ccontext(ss);
      mrbc_raise(vm, MRBC_CLASS(RuntimeError), "Dump failed");
      return;
    }
    suspend_vm_code = ss->vm_code;
    mrc_irep_free(ss->cc, ss->irep);
    ss->irep = NULL;
    free_ccontext(ss);
    ss->cc = NULL;
  }
  if (!suspend_vm_code) {
    mrbc_raise(vm, MRBC_CLASS(RuntimeError), "failed to compile suspend_vm_code");
    return;
  }

  ss->tcb = mrbc_tcb_new(MAX_REGS_SIZE, MRBC_TASK_DEFAULT_STATE, MRBC_TASK_DEFAULT_PRIORITY);
  mrbc_create_task(suspend_vm_code, ss->tcb);
  ss->tcb->vm.flag_permanence = 1;
  const char *name;
  if (0 == argc) {
    name = "sandbox";
  } else {
    name = (const char *)GET_STRING_ARG(1);
  }
  mrbc_set_task_name(ss->tcb, name);
  SET_RETURN(sandbox);
}

static void
c_sandbox_terminate(mrbc_vm *vm, mrbc_value *v, int argc)
{
  SS();
  mrbc_terminate_task(ss->tcb);
  SET_NIL_RETURN();
}

static void
c_sandbox_close(mrbc_vm *vm, mrbc_value *v, int argc)
{
  SS();
  sandbox_release_task(ss);
  SET_NIL_RETURN();
}

void
mrbc_sandbox_init(mrbc_vm *vm)
{
  mrbc_class *class_Sandbox = mrbc_define_class(vm, "Sandbox", mrbc_class_object);
  mrbc_define_destructor(class_Sandbox, mrbc_sandbox_free);
  /* a copy would share the task and its code */
  picorb_define_nocopy(vm, class_Sandbox);

  mrbc_define_method(vm, class_Sandbox, "compile", c_sandbox_compile);
  mrbc_define_method(vm, class_Sandbox, "compile_from_memory", c_sandbox_compile_from_memory);
  mrbc_define_method(vm, class_Sandbox, "resume_task", c_sandbox_resume);
  mrbc_define_method(vm, class_Sandbox, "execute", c_sandbox_execute);
  mrbc_define_method(vm, class_Sandbox, "state",   c_sandbox_state);
  mrbc_define_method(vm, class_Sandbox, "result",  c_sandbox_result);
  mrbc_define_method(vm, class_Sandbox, "error",   c_sandbox_error);
  mrbc_define_method(vm, class_Sandbox, "stop",    c_sandbox_stop);
  mrbc_define_method(vm, class_Sandbox, "suspend_task", c_sandbox_suspend);
  mrbc_define_method(vm, class_Sandbox, "free_parser", c_sandbox_free_parser);
  mrbc_define_method(vm, class_Sandbox, "exec_mrb", c_sandbox_exec_mrb);
  mrbc_define_method(vm, class_Sandbox, "exec_mrb_from_memory", c_sandbox_exec_mrb_from_memory);
  mrbc_define_method(vm, class_Sandbox, "new",     c_sandbox_new);
  mrbc_define_method(vm, class_Sandbox, "terminate", c_sandbox_terminate);
  mrbc_define_method(vm, class_Sandbox, "close", c_sandbox_close);
}
