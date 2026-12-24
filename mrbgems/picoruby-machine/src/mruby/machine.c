#include <string.h>
#include "mruby.h"
#include "mruby/gc.h"
#include "mruby/string.h"
#include "mruby/presym.h"
#include "mruby/array.h"
#include "mruby/numeric.h"
#include "mruby/proc.h"
#include "mruby/variable.h"
#if defined(PICORB_PLATFORM_POSIX)
#include "task.h"
#endif
#include "../../include/machine.h"
#include "../../include/hal.h"
#include "../../../picoruby-io-console/include/io-console.h"

static inline void
io_wait_for_input(mrb_state *mrb)
{
  Machine_tud_task();
  if (mrb_gc_scheduler_pending(mrb)) {
    mrb_gc_step(mrb);
  }
  picorb_hal_idle_cpu(mrb);
}

static mrb_value
mrb_s_tud_task(mrb_state *mrb, mrb_value klass)
{
  Machine_tud_task();
  return mrb_nil_value();
}

static mrb_value
mrb_s_tud_mounted_p(mrb_state *mrb, mrb_value klass)
{
  if (Machine_tud_mounted_q()) {
    return mrb_true_value();
  } else {
    return mrb_false_value();
  }
}

static mrb_value
mrb_s_bootsel_pressed_p(mrb_state *mrb, mrb_value klass)
{
#if defined(PICORB_PLATFORM_RP2)
  if (Machine_bootsel_pressed_q()) {
    return mrb_true_value();
  } else {
    return mrb_false_value();
  }
#else
  mrb_raise(mrb, E_NOTIMP_ERROR, "Machine.bootsel_pressed? is not supported on this platform");
#endif
}

static mrb_value
mrb_s_delay_ms(mrb_state *mrb, mrb_value klass)
{
  mrb_int ms;
  mrb_get_args(mrb, "i", &ms);
  if (ms < 0) {
    mrb_raise(mrb, E_ARGUMENT_ERROR, "delay time must be positive");
  }
  Machine_delay_ms((uint32_t)ms);
  return mrb_int_value(mrb, ms);
}

static mrb_value
mrb_s_busy_wait_ms(mrb_state *mrb, mrb_value klass)
{
  mrb_int ms;
  mrb_get_args(mrb, "i", &ms);
  if (ms < 0) {
    mrb_raise(mrb, E_ARGUMENT_ERROR, "delay time must be positive");
  }
  Machine_busy_wait_ms(ms);
  return mrb_int_value(mrb, ms);
}

/* The Ruby-visible Machine.sleep lives in mrblib; these two private
 * entry points are its C halves. The result enum keeps the exception
 * class honest: an SDK resource failure is not an ArgumentError. */
static void
machine_sleep_raise_unless_ok(mrb_state *mrb, machine_sleep_result_t res)
{
  switch (res) {
    case MACHINE_SLEEP_OK:
      break;
    case MACHINE_SLEEP_EINVAL:
      mrb_raise(mrb, E_ARGUMENT_ERROR, "invalid sleep argument");
      break;
    case MACHINE_SLEEP_EUNSUPPORTED:
      mrb_raise(mrb, E_NOTIMP_ERROR, "this sleep mode is not supported on this platform");
      break;
    case MACHINE_SLEEP_ERESOURCE:
      mrb_raise(mrb, E_RUNTIME_ERROR, "sleep: hardware resource unavailable");
      break;
    case MACHINE_SLEEP_ESTATE:
      mrb_raise(mrb, E_RUNTIME_ERROR, "sleep: machine state does not allow sleeping");
      break;
  }
}

static mrb_value
mrb_s__sleep_timer(mrb_state *mrb, mrb_value klass)
{
  mrb_bool deep;
  mrb_value msv;
  mrb_get_args(mrb, "bo", &deep, &msv);
  /* The mrblib wrapper validates too; this is the authority for a
   * direct private call. The port takes uint32_t: reject rather than
   * wrap. Taken as int64_t so that a Bignum past mrb_int (the case for
   * 2**32 under MRB_INT32) is range-checked here, not refused by "i". */
  int64_t ms = mrb_as_int64(mrb, msv);
  if (ms < 1 || 4294967295LL < ms) {
    mrb_raise(mrb, E_ARGUMENT_ERROR, "ms out of range");
  }
  machine_sleep_raise_unless_ok(mrb, Machine_sleep_timer(deep, (uint32_t)ms));
  return mrb_nil_value();
}

static mrb_value
mrb_s__sleep_gpio(mrb_state *mrb, mrb_value klass)
{
  mrb_bool deep, edge, high;
  mrb_value pinv;
  mrb_get_args(mrb, "bobb", &deep, &pinv, &edge, &high);
  /* Range-check BEFORE narrowing to int: 2**32 would otherwise truncate
   * to 0 and sleep on the wrong pin. Taken as int64_t for the same reason
   * as ms above. The port checks the platform pin count. */
  int64_t pin = mrb_as_int64(mrb, pinv);
  if (pin < 0 || 2147483647LL < pin) {
    mrb_raise(mrb, E_ARGUMENT_ERROR, "pin out of range");
  }
  machine_sleep_raise_unless_ok(mrb, Machine_sleep_gpio(deep, (int)pin, edge, high));
  return mrb_nil_value();
}

static mrb_value
mrb_s_unique_id(mrb_state *mrb, mrb_value klass)
{
  char id[33] = {0};
  if (Machine_get_unique_id(id)) {
    mrb_value ret = mrb_str_new_cstr(mrb, (const char *)id);
    return ret;
  } else {
    return mrb_nil_value();
  }
}

static mrb_value
mrb_s_read_memory(mrb_state *mrb, mrb_value klass)
{
  mrb_int addr, size;
  mrb_get_args(mrb, "ii", &addr, &size);
  return mrb_str_new(mrb, (const char *)(uintptr_t)addr, size);
}

static mrb_value
mrb_s_stack_usage(mrb_state *mrb, mrb_value klass)
{
  mrb_int usage = Machine_stack_usage();
  if (0 < usage) {
    return mrb_int_value(mrb, usage);
  } else {
    return mrb_nil_value();
  }
}

#if !defined(PICORB_PLATFORM_POSIX)
#include <time.h>
#endif

static mrb_value
mrb_s_set_hwclock(mrb_state *mrb, mrb_value self)
{
#if defined(PICORB_PLATFORM_POSIX)
  mrb_notimplement(mrb);
  return mrb_nil_value();
#else
  mrb_int tv_sec;
  mrb_get_args(mrb, "i", &tv_sec);
  const struct timespec ts = {
    .tv_sec = (time_t)tv_sec,
    .tv_nsec = 0
  };
  if (Machine_set_hwclock(&ts)) {
    return mrb_true_value();
  } else {
    mrb_raise(mrb, E_RUNTIME_ERROR, "Failed to set hwclock");
  }
#endif
}

static mrb_value
mrb_s_get_hwclock(mrb_state *mrb, mrb_value self)
{
#if defined(PICORB_PLATFORM_POSIX)
  mrb_notimplement(mrb);
  return mrb_nil_value();
#else
  struct timespec ts = {0};
  if (Machine_get_hwclock(&ts)) {
    mrb_value ary = mrb_ary_new_capa(mrb, 2);
    mrb_ary_set(mrb, ary, 0, mrb_int64_value(mrb, (int64_t)ts.tv_sec));
    mrb_ary_set(mrb, ary, 1, mrb_int_value(mrb, (mrb_int)ts.tv_nsec));
    return ary;
  } else {
    mrb_raise(mrb, E_RUNTIME_ERROR, "Failed to get hwclock");
  }
#endif
}

static mrb_value
mrb_s_uptime_us(mrb_state *mrb, mrb_value self)
{
  /* 64-bit counters: past mrb_int they become a Bignum instead of
     wrapping (a 32-bit mrb_int holds about 35 minutes of microseconds). */
  return mrb_uint64_value(mrb, Machine_uptime_us());
}

static mrb_value
mrb_s_board_millis(mrb_state *mrb, mrb_value self)
{
  return mrb_uint64_value(mrb, Machine_uptime_us() / 1000);
}

static mrb_value
mrb_s_uptime_formatted(mrb_state *mrb, mrb_value self)
{
  char buf[20] = {0};
  Machine_uptime_formatted(buf, sizeof(buf));
  return mrb_str_new_cstr(mrb, buf);
}


static mrb_noreturn void
raise_interrupt(mrb_state *mrb)
{
  struct RClass *classInterrupt = mrb_class_get_id(mrb, MRB_SYM(Interrupt));
  mrb_raise(mrb, classInterrupt, "SIGINT");
}

static mrb_noreturn void
raise_sigtstp(mrb_state *mrb)
{
  struct RClass *class_SignalException = mrb_class_get_id(mrb, MRB_SYM(SignalException));
  mrb_raise(mrb, class_SignalException, "SIGTSTP");
}

/* Let the console notice a Ctrl-C or Ctrl-Z. While a command of the host
 * has the terminal, its mode is the command's: the terminal is left as
 * it is, and this process gets no signal from it. */
static void
check_console(void)
{
#if defined(PICORB_PLATFORM_POSIX)
  if (Machine_host_terminal_p()) return;
#endif
  io_raw_bang(true);
  Machine_tud_task();
  io_cooked_bang();
}

static mrb_value
mrb_machine_check_signal(mrb_state *mrb, mrb_value self)
{
  check_console();
  if (sigint_status == MACHINE_SIGINT_RECEIVED) {
    sigint_status = MACHINE_SIG_NONE;
    raise_interrupt(mrb);
  }
  if (sigint_status == MACHINE_SIGTSTP_RECEIVED) {
    sigint_status = MACHINE_SIG_NONE;
    raise_sigtstp(mrb);
  }
  return mrb_nil_value();
}

/* Like check_signal but returns the pending signal as a symbol (:INT / :TSTP)
 * instead of raising Interrupt / SignalException. Lets a waiter (e.g. the
 * shell's JobControl.wait loop) handle Ctrl-C / Ctrl-Z with plain control flow
 * rather than rescuing exceptions. */
static mrb_value
mrb_machine_poll_signal(mrb_state *mrb, mrb_value self)
{
  check_console();
  if (sigint_status == MACHINE_SIGINT_RECEIVED) {
    sigint_status = MACHINE_SIG_NONE;
    return mrb_symbol_value(MRB_SYM(INT));
  }
  if (sigint_status == MACHINE_SIGTSTP_RECEIVED) {
    sigint_status = MACHINE_SIG_NONE;
    return mrb_symbol_value(MRB_SYM(TSTP));
  }
  return mrb_nil_value();
}

#if !defined(PICORB_PLATFORM_POSIX)
static size_t
print_sub(mrb_state *mrb, mrb_value obj)
{
  mrb_value str = mrb_funcall(mrb, obj, "to_s", 0);
  const char *cstr = RSTRING_PTR(str);
  size_t len = RSTRING_LEN(str);
  picorb_hal_write(1, cstr, len);
  return len;
}

static size_t
debug_print_sub(mrb_state *mrb, mrb_value obj)
{
  mrb_value str = mrb_funcall(mrb, obj, "to_s", 0);
  const char *cstr = RSTRING_PTR(str);
  size_t len = RSTRING_LEN(str);
  picorb_hal_write(2, cstr, len);
  return len;
}

static mrb_value
mrb_io_puts(mrb_state *mrb, mrb_value self)
{
  mrb_value *argv;
  mrb_int argc;
  mrb_get_args(mrb, "*", &argv, &argc);
  if (argc == 0) {
    picorb_hal_write(1, "\n", 1);
  } else {
    int ai = mrb_gc_arena_save(mrb);
    for (mrb_int i = 0; i < argc; i++) {
      print_sub(mrb, argv[i]);
      picorb_hal_write(1, "\n", 1);
    }
    mrb_gc_arena_restore(mrb, ai);
  }
  return mrb_nil_value();
}

static mrb_value
mrb_io_print(mrb_state *mrb, mrb_value self)
{
  mrb_value *argv;
  mrb_int argc;
  int ai = mrb_gc_arena_save(mrb);
  mrb_get_args(mrb, "*", &argv, &argc);
  for (mrb_int i = 0; i < argc; i++) {
    print_sub(mrb, argv[i]);
  }
  mrb_gc_arena_restore(mrb, ai);
  return mrb_nil_value();
}

static mrb_value
mrb_io_write(mrb_state *mrb, mrb_value self)
{
  mrb_value *argv;
  mrb_int argc;
  mrb_get_args(mrb, "*", &argv, &argc);
  size_t total = 0;
  for (mrb_int i = 0; i < argc; i++) {
    total += print_sub(mrb, argv[i]);
  }
  return mrb_int_value(mrb, total);
}
#endif

/* gets/getc read stdin through the HAL so Ctrl-C (byte 0x03) and the
 * pseudo-SIGINT set by the stdin reader become Interrupt. Compiled on
 * every platform; on POSIX they are wired to the STDIN singleton (see
 * mrblib/kernel.rb) so mruby-io keeps handling file IO. */
static mrb_value
mrb_io_gets(mrb_state *mrb, mrb_value self)
{
  mrb_value str = mrb_str_new(mrb, "", 0);
  char buf[1];
  while (true) {
    int c = picorb_hal_getchar();
    if (c == 3) {
      raise_interrupt(mrb);
    } else if (c == 26) {
      raise_sigtstp(mrb);
    } else if (c == HAL_GETCHAR_EOF) {
      if (RSTRING_LEN(str) == 0) {
        return mrb_nil_value();
      }
      break;
    } else if (0 <= c) {
      buf[0] = (char)c;
      mrb_str_cat(mrb, str, buf, 1);
      if (c == '\n' || c == '\r') {
        break;
      }
    } else {
      io_wait_for_input(mrb);
    }
  }
  return str;
}

static mrb_value
mrb_io_getc(mrb_state *mrb, mrb_value self)
{
  mrb_value str = mrb_io_gets(mrb, self);
  if (1 < RSTRING_LEN(str)) {
    mrb_str_resize(mrb, str, 1);
  }
  return str;
}

#if !defined(PICORB_PLATFORM_POSIX)
static mrb_value
mrb_io_read(mrb_state *mrb, mrb_value self)
{
  mrb_int len = -1;
  mrb_get_args(mrb, "|i", &len);
  if (len == 0) {
    return mrb_str_new(mrb, "", 0);
  }
  if (0 < len) {
    /* Read exactly len bytes (or until EOF) */
    mrb_value str = mrb_str_new(mrb, NULL, len);
    char *buf = RSTRING_PTR(str);
    mrb_int i;
    for (i = 0; i < len; ) {
      int c = picorb_hal_getchar();
      if (c == 3) {
        raise_interrupt(mrb);
      } else if (c == 26) {
        raise_sigtstp(mrb);
      } else if (c == HAL_GETCHAR_EOF) {
        break;
      } else if (0 <= c) {
        buf[i++] = (char)c;
      } else {
        io_wait_for_input(mrb);
      }
    }
    if (i < len) {
      mrb_str_resize(mrb, str, i);
    }
    return str;
  }
  /* No argument (or negative): read until EOF */
  mrb_value str = mrb_str_new(mrb, "", 0);
  char buf[1];
  while (true) {
    int c = picorb_hal_getchar();
    if (c == 3) {
      raise_interrupt(mrb);
    } else if (c == 26) {
      raise_sigtstp(mrb);
    } else if (c == HAL_GETCHAR_EOF) {
      break;
    } else if (0 <= c) {
      buf[0] = (char)c;
      mrb_str_cat(mrb, str, buf, 1);
    } else {
      io_wait_for_input(mrb);
    }
  }
  return str;
}
#endif

#if !defined(PICORB_PLATFORM_POSIX)
static mrb_value
mrb_s_debug_puts(mrb_state *mrb, mrb_value self)
{
  mrb_value *argv;
  mrb_int argc;
  mrb_get_args(mrb, "*", &argv, &argc);
  if (argc == 0) {
    picorb_hal_write(2, "\n", 1);
  } else {
    int ai = mrb_gc_arena_save(mrb);
    for (mrb_int i = 0; i < argc; i++) {
      debug_print_sub(mrb, argv[i]);
      picorb_hal_write(2, "\n", 1);
    }
    mrb_gc_arena_restore(mrb, ai);
  }
  return mrb_nil_value();
}
#endif

static mrb_value
mrb_s_exit(mrb_state *mrb, mrb_value self)
{
  mrb_int status = 0;
  mrb_get_args(mrb, "|i", &status);
  Machine_exit(status);
  return mrb_nil_value();
}

static mrb_value
mrb_s__reboot(mrb_state *mrb, mrb_value self)
{
#if defined(PICORB_PLATFORM_POSIX)
  Machine_reboot();
#else
  mrb_raise(mrb, E_NOTIMP_ERROR, "Machine._reboot is not supported on this platform");
#endif
  return mrb_nil_value();
}

static mrb_value
mrb_s__reboot_to_bootloader(mrb_state *mrb, mrb_value self)
{
#if defined(PICORB_PLATFORM_RP2)
  Machine_reboot_to_bootloader();
#else
  mrb_raise(mrb, E_NOTIMP_ERROR, "Machine.reboot(bootloader: true) is not supported on this platform");
#endif
  return mrb_nil_value();
}

#if defined(PICORB_PLATFORM_POSIX)
/* SIGINT for Ruby, on a POSIX process with no handler of its own (the
 * picoruby command; r2p2 has its shell's). The OS handler only notes the
 * signal. The scheduler service below then starts a task that delivers it
 * (the trapped Proc, or Interrupt), unless a waiting loop took the signal
 * first (Signal.__dispatch_pending). A second SIGINT before the first was
 * taken does what the OS does with the signal. */
static volatile sig_atomic_t sigint_pending = 0;
static bool sigint_trapped = false;
static bool sigint_ignored = false;   /* SIG_IGN, set here for a trap of "IGNORE" */

/* The signal is at the OS's default, so nothing else handles it */
static bool
sigint_default_p(void)
{
  struct sigaction current;
  return sigaction(SIGINT, NULL, &current) == 0 && current.sa_handler == SIG_DFL;
}

static void
on_sigint(int signum)
{
  if (sigint_pending) {
    signal(signum, SIG_DFL);
    raise(signum);
    return;
  }
  sigint_pending = 1;
}

/* Runs between two tasks, where no Ruby code may run: a pending SIGINT gets
 * a task of its own, ahead of the others. There is no task while no signal
 * is pending, since one that waits would keep the program from ending. */
static void
sigint_service(mrb_state *mrb, void *ud)
{
  (void)ud;
  if (!sigint_pending) return;
  mrb_value runner = mrb_iv_get(mrb, mrb_obj_value(mrb_module_get_id(mrb, MRB_SYM(Machine))),
                                MRB_SYM(__sigint_runner));
  if (!mrb_proc_p(runner)) return;
  sigint_pending = 0;
  int ai = mrb_gc_arena_save(mrb);
  mrb_create_task(mrb, mrb_proc_ptr(runner), mrb_str_new_lit(mrb, "SIGINT"),
                  mrb_fixnum_value(0), mrb_nil_value());
  mrb_gc_arena_restore(mrb, ai);
}

static void
install_on_sigint(void)
{
  struct sigaction sa;
  memset(&sa, 0, sizeof(sa));
  sa.sa_handler = on_sigint;
  sa.sa_flags = SA_RESTART;     /* a read in progress goes on */
  sigemptyset(&sa.sa_mask);
  sigaction(SIGINT, &sa, NULL);
}

static void
stop_catching_sigint(mrb_state *mrb)
{
  if (!sigint_trapped) return;
  picorb_scheduler_service_remove(mrb, sigint_service, NULL);
  sigint_trapped = false;
  sigint_pending = 0;
}

/* Machine.__trap_sigint(mode, runner = nil): how the process takes SIGINT
 * for Ruby. true: catch it for runner, the Proc a task runs for each
 * SIGINT (Ruby code). :ignore: SIG_IGN, as for a trap of "IGNORE"; a
 * command the program starts inherits it. false: the OS's own action, as
 * for a trap of "SYSTEM_DEFAULT". A signal something else handles already
 * (a process started with SIGINT ignored) is left as it is. Answers
 * whether the signal is caught. */
static mrb_value
mrb_s__trap_sigint(mrb_state *mrb, mrb_value self)
{
  mrb_value mode;
  mrb_value runner = mrb_nil_value();
  mrb_get_args(mrb, "o|o", &mode, &runner);
  if (mrb_proc_p(runner) && !MRB_PROC_CFUNC_P(mrb_proc_ptr(runner))) {
    mrb_iv_set(mrb, self, MRB_SYM(__sigint_runner), runner);
  }
  bool ours = sigint_trapped || sigint_ignored;
  if (mrb_symbol_p(mode) && mrb_symbol(mode) == MRB_SYM(ignore)) {
    if (!ours && !sigint_default_p()) return mrb_false_value();
    stop_catching_sigint(mrb);
    signal(SIGINT, SIG_IGN);
    sigint_ignored = true;
  }
  else if (mrb_test(mode)) {
    if (!sigint_trapped) {
      if (!ours && !sigint_default_p()) return mrb_false_value();
      picorb_scheduler_service_add(mrb, sigint_service, NULL);
      sigint_pending = 0;
      install_on_sigint();
      sigint_trapped = true;
    }
    sigint_ignored = false;
  }
  else if (ours) {
    stop_catching_sigint(mrb);
    signal(SIGINT, SIG_DFL);
    sigint_ignored = false;
  }
  return mrb_bool_value(sigint_trapped);
}

/* Machine.__sigint_pending?: was SIGINT caught since the last call? */
static mrb_value
mrb_s__sigint_pending_p(mrb_state *mrb, mrb_value self)
{
  if (!sigint_pending) return mrb_false_value();
  sigint_pending = 0;
  return mrb_true_value();
}

/* Machine.__host_terminal(to_host): hand the terminal to a command of the
 * host, or take it back (see Machine_host_terminal). The handover puts a
 * handler that does nothing in place of SIGINT's. A Ruby trap of SIGINT
 * stays all the same: CRuby runs it for a Ctrl-C that the command gets too.
 * A trap that a handler removed while the command ran stays removed. */
static mrb_value
mrb_s__host_terminal(mrb_state *mrb, mrb_value self)
{
  mrb_bool to_host;
  mrb_get_args(mrb, "b", &to_host);
  Machine_host_terminal(to_host);
  if (to_host) {
    if (sigint_trapped) install_on_sigint();
  }
  else if (!sigint_trapped && !Machine_host_terminal_p()) {
    struct sigaction current;
    if (sigaction(SIGINT, NULL, &current) == 0 && current.sa_handler == on_sigint) {
      signal(SIGINT, SIG_DFL);
    }
  }
  return mrb_nil_value();
}
#else
/* Elsewhere nothing catches SIGINT for a trap (r2p2's shell delivers it).
 * The methods exist all the same, so that mrblib needs no respond_to? on
 * the mruby VM. */
static mrb_value
mrb_s__trap_sigint(mrb_state *mrb, mrb_value self)
{
  mrb_value mode;
  mrb_value runner;
  mrb_get_args(mrb, "o|o", &mode, &runner);
  return mrb_false_value();
}

static mrb_value
mrb_s__sigint_pending_p(mrb_state *mrb, mrb_value self)
{
  return mrb_false_value();
}

static mrb_value
mrb_s__host_terminal(mrb_state *mrb, mrb_value self)
{
  mrb_bool to_host;
  mrb_get_args(mrb, "b", &to_host);
  return mrb_nil_value();
}
#endif

void
mrb_picoruby_machine_gem_init(mrb_state* mrb)
{
  mrb_define_class_id(mrb, MRB_SYM(IOError), E_STANDARD_ERROR);

  struct RClass *module_Machine = mrb_define_module_id(mrb, MRB_SYM(Machine));

  mrb_define_class_method_id(mrb, module_Machine, MRB_SYM(tud_task), mrb_s_tud_task, MRB_ARGS_NONE());
  mrb_define_class_method_id(mrb, module_Machine, MRB_SYM_Q(tud_mounted), mrb_s_tud_mounted_p, MRB_ARGS_NONE());
  mrb_define_class_method_id(mrb, module_Machine, MRB_SYM_Q(bootsel_pressed), mrb_s_bootsel_pressed_p, MRB_ARGS_NONE());

  mrb_define_class_method_id(mrb, module_Machine, MRB_SYM(delay_ms), mrb_s_delay_ms, MRB_ARGS_REQ(1));
  mrb_define_class_method_id(mrb, module_Machine, MRB_SYM(busy_wait_ms), mrb_s_busy_wait_ms, MRB_ARGS_REQ(1));
  {
    /* Private singleton methods: the C halves of Machine.sleep must
     * not be part of the public surface. Their names appear in
     * mrblib/machine.rb, so the presym table has them. */
    struct RClass *machine_singleton = mrb_singleton_class_ptr(mrb, mrb_obj_value(module_Machine));
    mrb_define_private_method_id(mrb, machine_singleton, MRB_SYM(_sleep_timer), mrb_s__sleep_timer, MRB_ARGS_REQ(2));
    mrb_define_private_method_id(mrb, machine_singleton, MRB_SYM(_sleep_gpio), mrb_s__sleep_gpio, MRB_ARGS_REQ(4));
  }
  mrb_define_class_method_id(mrb, module_Machine, MRB_SYM(unique_id), mrb_s_unique_id, MRB_ARGS_NONE());
  mrb_define_class_method_id(mrb, module_Machine, MRB_SYM(read_memory), mrb_s_read_memory, MRB_ARGS_REQ(2));
  mrb_define_class_method_id(mrb, module_Machine, MRB_SYM(stack_usage), mrb_s_stack_usage, MRB_ARGS_NONE());

  mrb_define_class_method_id(mrb, module_Machine, MRB_SYM(set_hwclock), mrb_s_set_hwclock, MRB_ARGS_REQ(1));
  mrb_define_class_method_id(mrb, module_Machine, MRB_SYM(get_hwclock), mrb_s_get_hwclock, MRB_ARGS_NONE());
  mrb_define_class_method_id(mrb, module_Machine, MRB_SYM(uptime_us), mrb_s_uptime_us, MRB_ARGS_NONE());
  mrb_define_class_method_id(mrb, module_Machine, MRB_SYM(board_millis), mrb_s_board_millis, MRB_ARGS_NONE());
  mrb_define_class_method_id(mrb, module_Machine, MRB_SYM(uptime_formatted), mrb_s_uptime_formatted, MRB_ARGS_NONE());

  mrb_define_class_method_id(mrb, module_Machine, MRB_SYM(exit), mrb_s_exit, MRB_ARGS_OPT(1));
  mrb_define_class_method_id(mrb, module_Machine, MRB_SYM(_reboot), mrb_s__reboot, MRB_ARGS_NONE());
  mrb_define_class_method_id(mrb, module_Machine, MRB_SYM(_reboot_to_bootloader), mrb_s__reboot_to_bootloader, MRB_ARGS_NONE());
  mrb_define_class_method_id(mrb, module_Machine, MRB_SYM(check_signal), mrb_machine_check_signal, MRB_ARGS_NONE());
  mrb_define_class_method_id(mrb, module_Machine, MRB_SYM(poll_signal), mrb_machine_poll_signal, MRB_ARGS_NONE());

#if !defined(PICORB_PLATFORM_POSIX)
  mrb_define_class_method_id(mrb, module_Machine, MRB_SYM(debug_puts), mrb_s_debug_puts, MRB_ARGS_ANY());

  struct RClass *class_IO = mrb_define_class_id(mrb, MRB_SYM(IO), mrb->object_class);
  mrb_define_method_id(mrb, class_IO, MRB_SYM(puts), mrb_io_puts, MRB_ARGS_ANY());
  mrb_define_method_id(mrb, class_IO, MRB_SYM(print), mrb_io_print, MRB_ARGS_ANY());
  mrb_define_method_id(mrb, class_IO, MRB_SYM(write), mrb_io_write, MRB_ARGS_ANY());
  mrb_define_method_id(mrb, class_IO, MRB_SYM(read), mrb_io_read, MRB_ARGS_OPT(1));
  mrb_define_method_id(mrb, class_IO, MRB_SYM(gets), mrb_io_gets, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_IO, MRB_SYM(getc), mrb_io_getc, MRB_ARGS_NONE());
#else
  /* POSIX keeps mruby-io for general IO (files), but stdin must be read
   * through the HAL ring buffer so Ctrl-C becomes Interrupt. mrblib/kernel.rb
   * wires these onto the STDIN singleton. */
  mrb_define_class_method_id(mrb, module_Machine, MRB_SYM(_stdin_gets), mrb_io_gets, MRB_ARGS_NONE());
  mrb_define_class_method_id(mrb, module_Machine, MRB_SYM(_stdin_getc), mrb_io_getc, MRB_ARGS_NONE());
#endif
  mrb_define_class_method_id(mrb, module_Machine, MRB_SYM(__trap_sigint), mrb_s__trap_sigint, MRB_ARGS_ARG(1, 1));
  mrb_define_class_method_id(mrb, module_Machine, MRB_SYM_Q(__sigint_pending), mrb_s__sigint_pending_p, MRB_ARGS_NONE());
  mrb_define_class_method_id(mrb, module_Machine, MRB_SYM(__host_terminal), mrb_s__host_terminal, MRB_ARGS_REQ(1));
}

void
mrb_picoruby_machine_gem_final(mrb_state* mrb)
{
#if defined(PICORB_PLATFORM_POSIX)
  if (sigint_trapped) {
    signal(SIGINT, SIG_DFL);
    picorb_scheduler_service_remove(mrb, sigint_service, NULL);
    sigint_trapped = false;
    sigint_pending = 0;
  }
#endif
}
