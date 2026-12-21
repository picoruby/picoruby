#include <emscripten.h>

#include "mruby.h"
#include "mruby/array.h"
#include "mruby/class.h"
#include "mruby/proc.h"
#include "mruby/gc.h"
#include "mruby/internal.h"
#include "mruby/string.h"

#include "mruby_compiler.h"
#include "mrc_debug.h"
#include "mrc_utils.h"
#include "task.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define picorb_utf8_from_locale(p, l) ((char*)(p))
#define picorb_utf8_free(p)

//extern void mrb_init_picoruby_gems(mrb_state *mrb);
extern void mrb_js_init(mrb_state *mrb);
extern void mrb_websocket_init(mrb_state *mrb);
#ifdef PICORB_DEBUG
extern void mrb_wasm_debugger_init(mrb_state *mrb);
#endif
extern void mrb_ble_init(mrb_state *mrb);
extern void mrb_web_serial_init(mrb_state *mrb);
extern void mrb_regexp_init(mrb_state *mrb);

extern mrb_state *global_mrb; /* defined in mruby-compiler (ccontext.c) */
mrb_value main_task = {0};

#define MRB_WASM_STEP_UNINITIALIZED -1
#define MRB_WASM_STEP_IDLE           0
#define MRB_WASM_STEP_PROGRESS       1
#define MRB_WASM_STEP_EXCEPTION      2

EMSCRIPTEN_KEEPALIVE int mrb_run_step_status(void);

/* Print the Ruby backtrace of an exception that ended a task. Without it
   the "Exception in task" line names the error but not the code path,
   which is the one thing a page developer needs. */
static void
print_task_backtrace(mrb_state *mrb, mrb_value exc)
{
  mrb_value bt = mrb_exc_backtrace(mrb, exc);
  if (mrb->exc) {
    mrb->exc = NULL;
    return;
  }
  if (!mrb_array_p(bt)) return;
  for (mrb_int i = 0; i < RARRAY_LEN(bt); i++) {
    mrb_value line = RARRAY_PTR(bt)[i];
    if (mrb_string_p(line)) {
      fprintf(stderr, "  %s\n", RSTRING_PTR(line));
    }
  }
}

static void
log_exception_with_backtrace(mrb_state *mrb, mrb_value exc)
{
  mrb_value exc_str = mrb_inspect(mrb, exc);
  if (mrb->exc) {
    fprintf(stderr, "Exception in task (failed to inspect exception)\n");
    mrb->exc = NULL;
    return;
  }
  fprintf(stderr, "Exception in task: %s\n", RSTRING_PTR(exc_str));
  print_task_backtrace(mrb, exc);
}

static mrb_bool
log_task_exception(mrb_state *mrb, mrb_value result)
{
  if (mrb_exception_p(result)) {
    log_exception_with_backtrace(mrb, result);
    return TRUE;
  }
  else if (mrb->exc) {
    mrb_value exc = mrb_obj_value(mrb->exc);
    mrb->exc = NULL;
    log_exception_with_backtrace(mrb, exc);
    return TRUE;
  }
  return FALSE;
}

void*
FILE_physical_address(void* p)
{
  return p;
}

size_t
FILE_sector_size(void* p)
{
  return 1;
}

EMSCRIPTEN_KEEPALIVE
void
mrb_tick_wasm(void)
{
  if (!global_mrb) return;
  mrb_tick(global_mrb);
}

EMSCRIPTEN_KEEPALIVE
int
mrb_run_step(void)
{
  int status = mrb_run_step_status();
  if (status == MRB_WASM_STEP_UNINITIALIZED) return -1;

  // Compatibility API: keep returning 0 even when idle or a task exception was
  // logged, so callbacks like event listeners can still arrive later.
  return 0;
}

EMSCRIPTEN_KEEPALIVE
int
mrb_run_step_status(void)
{
  if (!global_mrb) return MRB_WASM_STEP_UNINITIALIZED;

  mrb_state *mrb = global_mrb;
  mrb_bool had_ready_task = (q_ready_ != NULL);
  mrb_bool had_gc_work = mrb_gc_scheduler_pending(mrb);
  mrb_value result = mrb_task_run_once(mrb);

  if (log_task_exception(mrb, result)) {
    /* Continue scheduler; one task exception must not stop others */
    return MRB_WASM_STEP_EXCEPTION;
  }

  if (had_ready_task || had_gc_work || !mrb_nil_p(result)) {
    return MRB_WASM_STEP_PROGRESS;
  }

  return MRB_WASM_STEP_IDLE;
}

EMSCRIPTEN_KEEPALIVE
int
mrb_gc_scheduler_pending_wasm(void)
{
  if (!global_mrb) return MRB_WASM_STEP_UNINITIALIZED;
  return mrb_gc_scheduler_pending(global_mrb) ? 1 : 0;
}

// Forward declarations to avoid including mruby/irep.h and mruby/dump.h and causing redefinition errors.
struct mrb_irep;
void mrb_irep_decref(mrb_state *mrb, struct mrb_irep *irep);
struct mrb_irep* mrb_read_irep_buf(mrb_state *mrb, const void *buf, size_t bufsize);

/* Create a task that owns irep. The caller's reference goes away, so the irep
   is freed with the last proc made from it. The task is a GC root by itself
   (mrb_gc_register), and JS calls in at the root context where nothing else
   restores the arena: an entry left there would keep the proc forever. */
static mrb_value
create_task_with_irep(mrc_ccontext *cc, mrc_irep *irep, mrb_value name)
{
  int ai = mrb_gc_arena_save(global_mrb);
  mrb_value task = mrc_create_task(cc, irep, name, mrb_nil_value(), mrb_obj_value(global_mrb->object_class));
  mrb_irep_decref(global_mrb, (struct mrb_irep *)irep);
  mrb_gc_arena_restore(global_mrb, ai);
  return task;
}

EMSCRIPTEN_KEEPALIVE
int
picorb_init(void)
{
  global_mrb = mrb_open();
  if (MRB_OPEN_FAILURE(global_mrb)) {
    /* Either the allocation failed or a gem init raised. Without this
       check the exception is silently dropped and every gem after the
       one that raised is left uninitialized, which surfaces later only
       as unrelated NameErrors. */
    fprintf(stderr, "Failed to initialize mruby state\n");
    mrb_print_error(global_mrb); /* handles NULL */
    mrb_close(global_mrb);       /* handles NULL */
    global_mrb = NULL;
    return -1;
  }
  mrb_gc_scheduler_driven(global_mrb, TRUE);

 // mrb_init_picoruby_gems(global_mrb);
  mrb_js_init(global_mrb);
  mrb_websocket_init(global_mrb);
#ifdef PICORB_DEBUG
  mrb_wasm_debugger_init(global_mrb);
#endif
  mrb_ble_init(global_mrb);
  mrb_web_serial_init(global_mrb);
  mrb_regexp_init(global_mrb);

  const uint8_t *script = (const uint8_t *)"Task.current.suspend";
  size_t size = strlen((const char *)script);
  mrc_ccontext *cc = mrc_ccontext_new(global_mrb);
  if (!cc) {
    fprintf(stderr, "Failed to create compiler context\n");
    return -1;
  }
  mrc_irep *irep = mrc_load_string_cxt(cc, &script, size);
  if (!irep) {
    fprintf(stderr, "Failed to compile main task script\n");
    mrc_ccontext_free(cc);
    return -1;
  }

  main_task = create_task_with_irep(cc, irep, mrb_str_new_lit(global_mrb, "main"));
  mrc_ccontext_free(cc);

  return 0;
}

EMSCRIPTEN_KEEPALIVE
int
picorb_create_task(const char *code)
{
  if (!global_mrb) {
    fprintf(stderr, "mruby state not initialized\n");
    return -1;
  }

  char* utf8 = picorb_utf8_from_locale(code, -1);
  if (!utf8) {
    fprintf(stderr, "Failed to convert code to UTF-8\n");
    return -1;
  }

  mrc_ccontext *cc = mrc_ccontext_new(global_mrb);
  if (!cc) {
    fprintf(stderr, "Failed to create mruby compiler context\n");
    picorb_utf8_free(utf8);
    return -1;
  }

  const uint8_t *script_ptr = (const uint8_t *)utf8;
  size_t size = strlen(utf8);
  mrc_irep *irep = mrc_load_string_cxt(cc, &script_ptr, size);

  picorb_utf8_free(utf8);

  if (!irep) {
    fprintf(stderr, "Failed to compile script\n");
    mrc_ccontext_free(cc);
    return -1;
  }

  mrb_value task = create_task_with_irep(cc, irep, mrb_nil_value());
  mrc_ccontext_free(cc);

  if (mrb_nil_p(task)) {
    fprintf(stderr, "Failed to create task\n");
    return -1;
  }

  if (global_mrb->exc) {
    mrb_value exc = mrb_obj_value(global_mrb->exc);
    global_mrb->exc = NULL;
    mrb_value exc_str = mrb_inspect(global_mrb, exc);
    if (global_mrb->exc) {
      fprintf(stderr, "Ruby exception (failed to inspect exception)\n");
      global_mrb->exc = NULL;
    } else {
      fprintf(stderr, "Ruby exception: %s\n", RSTRING_PTR(exc_str));
    }
    return -1;
  }

  return 0;
}

/* picorb_create_task_with_filename - compile Ruby string with a given filename.
 * The filename is stored in the irep debug_info, enabling accurate source
 * locations in error messages and step/next output (equivalent to
 * `mrbc -g <filename>`). */
EMSCRIPTEN_KEEPALIVE
int
picorb_create_task_with_filename(const char *code, const char *filename)
{
  if (!global_mrb) {
    fprintf(stderr, "mruby state not initialized\n");
    return -1;
  }

  char* utf8 = picorb_utf8_from_locale(code, -1);
  if (!utf8) {
    fprintf(stderr, "Failed to convert code to UTF-8\n");
    return -1;
  }

  mrc_ccontext *cc = mrc_ccontext_new(global_mrb);
  if (!cc) {
    fprintf(stderr, "Failed to create mruby compiler context\n");
    picorb_utf8_free(utf8);
    return -1;
  }

  if (filename && *filename) {
    mrc_ccontext_filename(cc, filename);
  }

  const uint8_t *script_ptr = (const uint8_t *)utf8;
  size_t size = strlen(utf8);
  mrc_irep *irep = mrc_load_string_cxt(cc, &script_ptr, size);

  picorb_utf8_free(utf8);

  if (!irep) {
    fprintf(stderr, "Failed to compile script\n");
    mrc_ccontext_free(cc);
    return -1;
  }

  mrb_value task = create_task_with_irep(cc, irep, mrb_nil_value());
  mrc_ccontext_free(cc);

  if (mrb_nil_p(task)) {
    fprintf(stderr, "Failed to create task\n");
    return -1;
  }

  if (global_mrb->exc) {
    mrb_value exc = mrb_obj_value(global_mrb->exc);
    global_mrb->exc = NULL;
    mrb_value exc_str = mrb_inspect(global_mrb, exc);
    if (global_mrb->exc) {
      fprintf(stderr, "Ruby exception (failed to inspect exception)\n");
      global_mrb->exc = NULL;
    } else {
      fprintf(stderr, "Ruby exception: %s\n", RSTRING_PTR(exc_str));
    }
    return -1;
  }

  return 0;
}

EMSCRIPTEN_KEEPALIVE
int
picorb_create_task_from_mrb(const char *mrb_data, size_t data_len)
{
  if (!global_mrb) {
    fprintf(stderr, "mruby state not initialized\n");
    return -1;
  }

  // mrb_read_irep_buf returns `mrb_irep*`, but `mrc_create_task` expects `mrc_irep*`.
  // Other parts of the codebase suggest a direct cast is acceptable as the structs are compatible.
  mrc_irep *irep = (mrc_irep *)mrb_read_irep_buf(global_mrb, (const uint8_t *)mrb_data, data_len);

  if (!irep) {
    fprintf(stderr, "Failed to load mrb data\n");
    return -1;
  }

  mrc_ccontext *cc = mrc_ccontext_new(global_mrb);
  if (!cc) {
    fprintf(stderr, "Failed to create mruby compiler context\n");
    return -1;
  }

  mrb_value task = create_task_with_irep(cc, irep, mrb_nil_value());
  mrc_ccontext_free(cc);

  if (mrb_nil_p(task)) {
    fprintf(stderr, "Failed to create task from mrb\n");
    return -1;
  }

  if (global_mrb->exc) {
    mrb_value exc = mrb_obj_value(global_mrb->exc);
    global_mrb->exc = NULL;
    mrb_value exc_str = mrb_inspect(global_mrb, exc);
    if (global_mrb->exc) {
      fprintf(stderr, "Ruby exception in mrb task (failed to inspect exception)\n");
      global_mrb->exc = NULL;
    } else {
      fprintf(stderr, "Ruby exception in mrb task: %s\n", RSTRING_PTR(exc_str));
    }
    return -1;
  }

  return 0;
}

/*
 * sleep, sleep_ms and usleep at the real time.
 *
 * A sleeping task wakes at "the tick count now + the ticks of the wait".
 * The tick count is behind the clock here: the host loop of the browser
 * (init.iife.js) gives the ticks between two runs of the scheduler, so no
 * tick comes while Ruby code runs with no wait in it. The host loop then
 * gives the late ticks all at once, and they went off the wait: after
 * 40 ms of work, sleep_ms 50 took 8 ms and sleep_ms 30 took none.
 *
 * Each of the three methods first asks the host loop for the late ticks,
 * then calls the function of mruby-task. The call is a plain C call in
 * the frame of the method, so the task still parks as it did.
 * A host without picorubySyncTick (the Node runner) changes nothing.
 */
EM_JS(void, sync_tick_with_host, (void), {
  if (Module.picorubySyncTick) Module.picorubySyncTick();
});

static mrb_func_t task_sleep_func;
static mrb_func_t task_sleep_ms_func;
static mrb_func_t task_usleep_func;

static mrb_value
mrb_wasm_sleep(mrb_state *mrb, mrb_value self)
{
  sync_tick_with_host();
  return task_sleep_func(mrb, self);
}

static mrb_value
mrb_wasm_sleep_ms(mrb_state *mrb, mrb_value self)
{
  sync_tick_with_host();
  return task_sleep_ms_func(mrb, self);
}

static mrb_value
mrb_wasm_usleep(mrb_state *mrb, mrb_value self)
{
  sync_tick_with_host();
  return task_usleep_func(mrb, self);
}

/* Put func in front of the C function that mruby-task defined for name.
   The method keeps its function when that is not a C function. */
static void
wrap_sleep_method(mrb_state *mrb, const char *name, mrb_func_t *original, mrb_func_t func, mrb_aspec aspec)
{
  struct RClass *c = mrb->kernel_module;
  mrb_method_t m = mrb_method_search_vm(mrb, &c, mrb_intern_cstr(mrb, name));
  if (MRB_METHOD_UNDEF_P(m) || !MRB_METHOD_CFUNC_P(m)) return;
  *original = MRB_METHOD_CFUNC(m);
  mrb_define_module_function(mrb, mrb->kernel_module, name, func, aspec);
}

void
mrb_picoruby_wasm_gem_init(mrb_state* mrb)
{
  wrap_sleep_method(mrb, "sleep", &task_sleep_func, mrb_wasm_sleep, MRB_ARGS_OPT(1));
  wrap_sleep_method(mrb, "sleep_ms", &task_sleep_ms_func, mrb_wasm_sleep_ms, MRB_ARGS_REQ(1));
  wrap_sleep_method(mrb, "usleep", &task_usleep_func, mrb_wasm_usleep, MRB_ARGS_REQ(1));
  mrb_js_init(mrb);
  mrb_websocket_init(mrb);
  mrb_ble_init(mrb);
  mrb_web_serial_init(mrb);
  mrb_regexp_init(mrb);
}

void
mrb_picoruby_wasm_gem_final(mrb_state* mrb)
{
}
