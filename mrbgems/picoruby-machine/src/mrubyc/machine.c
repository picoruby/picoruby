#include "mrubyc.h"
#include "../../include/machine.h"
#include "../../../picoruby-io-console/include/io-console.h"


static void
c_Machine_tud_task(mrbc_vm *vm, mrbc_value *v, int argc)
{
  Machine_tud_task();
  SET_NIL_RETURN();
}

static void
c_Machine_tud_mounted_q(mrbc_vm *vm, mrbc_value *v, int argc)
{
  if (Machine_tud_mounted_q()) {
    SET_TRUE_RETURN();
  } else {
    SET_FALSE_RETURN();
  }
}

static void
c_Machine_bootsel_pressed_q(mrbc_vm *vm, mrbc_value *v, int argc)
{
#if defined(PICORB_PLATFORM_RP2)
  if (Machine_bootsel_pressed_q()) {
    SET_TRUE_RETURN();
  } else {
    SET_FALSE_RETURN();
  }
#else
  mrbc_raise(vm, MRBC_CLASS(NotImplementedError), "Machine.bootsel_pressed? is not supported on this platform");
#endif
}

static void
c_Machine_delay_ms(mrbc_vm *vm, mrbc_value *v, int argc)
{
  if (argc != 1) {
    mrbc_raise(vm, MRBC_CLASS(ArgumentError), "wrong number of arguments");
    return;
  }
  if (GET_TT_ARG(1) != MRBC_TT_FIXNUM) {
    mrbc_raise(vm, MRBC_CLASS(ArgumentError), "wrong type of arguments");
    return;
  }
  uint32_t ms = GET_INT_ARG(1);
  Machine_delay_ms(ms);
  SET_INT_RETURN(ms);
}

static void
c_Machine_busy_wait_ms(mrbc_vm *vm, mrbc_value *v, int argc)
{
  if (argc != 1) {
    mrbc_raise(vm, MRBC_CLASS(ArgumentError), "wrong number of arguments");
    return;
  }
  if (GET_TT_ARG(1) != MRBC_TT_FIXNUM) {
    mrbc_raise(vm, MRBC_CLASS(ArgumentError), "wrong type of arguments");
    return;
  }
  uint32_t ms = GET_INT_ARG(1);
  Machine_busy_wait_ms(ms);
  SET_INT_RETURN(ms);
}

/* The Ruby-visible Machine.sleep lives in mrblib; these two entry
 * points are its C halves, symmetric with the mruby glue. The result
 * enum keeps the exception class honest: an SDK resource failure is
 * not an ArgumentError. */
static bool
machine_sleep_raised(mrbc_vm *vm, machine_sleep_result_t res)
{
  switch (res) {
    case MACHINE_SLEEP_OK:
      return false;
    case MACHINE_SLEEP_EINVAL:
      mrbc_raise(vm, MRBC_CLASS(ArgumentError), "invalid sleep argument");
      return true;
    case MACHINE_SLEEP_EUNSUPPORTED:
      mrbc_raise(vm, MRBC_CLASS(NotImplementedError), "this sleep mode is not supported on this platform");
      return true;
    case MACHINE_SLEEP_ERESOURCE:
      mrbc_raise(vm, MRBC_CLASS(RuntimeError), "sleep: hardware resource unavailable");
      return true;
    case MACHINE_SLEEP_ESTATE:
      mrbc_raise(vm, MRBC_CLASS(RuntimeError), "sleep: machine state does not allow sleeping");
      return true;
  }
  return true;
}

static bool
machine_sleep_bool_arg(mrbc_vm *vm, mrbc_value *v, int i, bool *out)
{
  if (v[i].tt == MRBC_TT_TRUE) { *out = true; return true; }
  if (v[i].tt == MRBC_TT_FALSE) { *out = false; return true; }
  mrbc_raise(vm, MRBC_CLASS(ArgumentError), "wrong type of arguments");
  return false;
}

static void
c_Machine__sleep_timer(mrbc_vm *vm, mrbc_value *v, int argc)
{
  if (argc != 2) {
    mrbc_raise(vm, MRBC_CLASS(ArgumentError), "wrong number of arguments");
    return;
  }
  bool deep;
  if (!machine_sleep_bool_arg(vm, v, 1, &deep)) return;
  if (GET_TT_ARG(2) != MRBC_TT_FIXNUM) {
    mrbc_raise(vm, MRBC_CLASS(ArgumentError), "wrong type of arguments");
    return;
  }
  mrbc_int_t ms = GET_INT_ARG(2);
  /* The mrblib wrapper checks the lower bound too; this is the
   * authority for a direct private call. The port takes uint32_t:
   * reject rather than wrap. */
  if (ms < 1) {
    mrbc_raise(vm, MRBC_CLASS(ArgumentError), "ms out of range");
    return;
  }
#if defined(MRBC_INT64)
  /* A 32-bit mrbc_int_t cannot hold a value above the upper bound. */
  if (4294967295LL < (int64_t)ms) {
    mrbc_raise(vm, MRBC_CLASS(ArgumentError), "ms out of range");
    return;
  }
#endif
  if (machine_sleep_raised(vm, Machine_sleep_timer(deep, (uint32_t)ms))) return;
  SET_NIL_RETURN();
}

static void
c_Machine__sleep_gpio(mrbc_vm *vm, mrbc_value *v, int argc)
{
  if (argc != 4) {
    mrbc_raise(vm, MRBC_CLASS(ArgumentError), "wrong number of arguments");
    return;
  }
  bool deep, edge, high;
  if (!machine_sleep_bool_arg(vm, v, 1, &deep)) return;
  if (GET_TT_ARG(2) != MRBC_TT_FIXNUM) {
    mrbc_raise(vm, MRBC_CLASS(ArgumentError), "wrong type of arguments");
    return;
  }
  if (!machine_sleep_bool_arg(vm, v, 3, &edge)) return;
  if (!machine_sleep_bool_arg(vm, v, 4, &high)) return;
  mrbc_int_t pin = GET_INT_ARG(2);
  /* Range-check BEFORE narrowing to int: a 64-bit 2**32 would
   * otherwise truncate to 0 and sleep on the wrong pin. The port
   * checks the platform pin count. */
  if (pin < 0 || 2147483647LL < (int64_t)pin) {
    mrbc_raise(vm, MRBC_CLASS(ArgumentError), "pin out of range");
    return;
  }
  if (machine_sleep_raised(vm, Machine_sleep_gpio(deep, (int)pin, edge, high))) return;
  SET_NIL_RETURN();
}

static void
c_Machine_unique_id(mrbc_vm *vm, mrbc_value *v, int argc)
{
  if (argc != 0) {
    mrbc_raise(vm, MRBC_CLASS(ArgumentError), "wrong number of arguments");
    return;
  }
  char id[33] = {0};
  if (Machine_get_unique_id(id)) {
    mrbc_value ret = mrbc_string_new_cstr(vm, (const char *)id);
    SET_RETURN(ret);
  } else {
    SET_NIL_RETURN();
  }
}

static void
c_Machine_read_memory(mrbc_vm *vm, mrbc_value *v, int argc)
{
  const void *addr = (const void *)(uintptr_t)GET_INT_ARG(1);
  uint32_t size = GET_INT_ARG(2);
  mrbc_value ret = mrbc_string_new(vm, addr, size);
  SET_RETURN(ret);
}

static void
c_Machine_stack_usage(mrbc_vm *vm, mrbc_value *v, int argc)
{
  mrbc_int_t usage = Machine_stack_usage();
  if (0 < usage) {
    SET_INT_RETURN(usage);
  } else {
    SET_NIL_RETURN();
  }
}

#if !defined(PICORB_PLATFORM_POSIX)
#include <time.h>
#endif

static void
c_Machine_set_hwclock(mrbc_vm *vm, mrbc_value *v, int argc)
{
#if defined(PICORB_PLATFORM_POSIX)
  mrbc_raise(vm, MRBC_CLASS(NotImplementedError), "Not implemented");
#else
  if (argc != 1) {
    mrbc_raise(vm, MRBC_CLASS(ArgumentError), "wrong number of arguments");
    return;
  }
  if (GET_TT_ARG(1) != MRBC_TT_INTEGER) {
    mrbc_raise(vm, MRBC_CLASS(ArgumentError), "wrong type of arguments");
    return;
  }
  const struct timespec ts = {
    .tv_sec = (time_t)GET_INT_ARG(1),
    .tv_nsec = 0
  };
  if (Machine_set_hwclock(&ts)) {
    SET_TRUE_RETURN();
  } else {
    mrbc_raise(vm, MRBC_CLASS(RuntimeError), "Failed to set hwclock");
  }
#endif
}

static void
c_Machine_get_hwclock(mrbc_vm *vm, mrbc_value *v, int argc)
{
#if defined(PICORB_PLATFORM_POSIX)
  mrbc_raise(vm, MRBC_CLASS(NotImplementedError), "Not implemented");
#else
  struct timespec ts = {0};
  if (Machine_get_hwclock(&ts)) {
    mrbc_value ary = mrbc_array_new(vm, 2);
    mrbc_array_set(&ary, 0, &mrbc_integer_value((mrbc_int_t)ts.tv_sec));
    mrbc_array_set(&ary, 1, &mrbc_integer_value((mrbc_int_t)ts.tv_nsec));
    SET_RETURN(ary);
  } else {
    mrbc_raise(vm, MRBC_CLASS(RuntimeError), "Failed to get hwclock");
  }
#endif
}

static void
c_Machine_uptime_us(mrbc_vm *vm, mrbc_value *v, int argc)
{
  SET_INT_RETURN((mrbc_uint_t)Machine_uptime_us());
}

static void
c_Machine_board_millis(mrbc_vm *vm, mrbc_value *v, int argc)
{
  SET_INT_RETURN((mrbc_uint_t)(Machine_uptime_us() / 1000));
}

static void
c_Machine_uptime_formatted(mrbc_vm *vm, mrbc_value *v, int argc)
{
  char buf[20] = {0};
  Machine_uptime_formatted(buf, sizeof(buf));
  mrbc_value ret = mrbc_string_new_cstr(vm, buf);
  SET_RETURN(ret);
}

static void
c_Machine_debug_puts(mrbc_vm *vm, mrbc_value *v, int argc)
{
  if (argc == 0) {
    picorb_hal_write(2, "\n", 1);
  } else {
    for (int i = 1; i <= argc; i++) {
      mrbc_value arg = GET_ARG(i);
      mrbc_value str = mrbc_send(vm, v, argc, &arg, "to_s", 0);
      if (str.tt == MRBC_TT_STRING) {
        picorb_hal_write(2, (const char *)str.string->data, str.string->size);
        picorb_hal_write(2, "\n", 1);
      }
    }
  }
}

static void
c_Machine_exit(mrbc_vm *vm, mrbc_value *v, int argc)
{
  int status;
  if (argc == 0) {
    status = 0;
  } else if (argc == 1) {
    if (GET_TT_ARG(1) != MRBC_TT_INTEGER) {
      mrbc_raise(vm, MRBC_CLASS(ArgumentError), "wrong type of arguments");
      return;
    }
    status = GET_INT_ARG(1);
  } else {
    mrbc_raise(vm, MRBC_CLASS(ArgumentError), "wrong number of arguments");
    return;
  }
  Machine_exit(status);
  SET_NIL_RETURN();
}

static void
c_Machine__reboot(mrbc_vm *vm, mrbc_value *v, int argc)
{
#if defined(PICORB_PLATFORM_POSIX)
  Machine_reboot();
#else
  mrbc_raise(vm, MRBC_CLASS(RuntimeError), "Machine.reboot is not available on this platform. Use Watchdog.reboot instead.");
#endif
  SET_NIL_RETURN();
}

static void
c_Machine__reboot_to_bootloader(mrbc_vm *vm, mrbc_value *v, int argc)
{
#if defined(PICORB_PLATFORM_RP2)
  Machine_reboot_to_bootloader();
#else
  mrbc_raise(vm, MRBC_CLASS(NotImplementedError), "Machine.reboot(bootloader: true) is not supported on this platform");
#endif
  SET_NIL_RETURN();
}

static void
raise_interrupt(mrbc_vm *vm)
{
  mrbc_class *interrupt = mrbc_get_class_by_name("Interrupt");
  mrbc_raise(vm, interrupt, "Interrupted");
}

static void
raise_sigtstp(mrbc_vm *vm)
{
  mrbc_class *cls = mrbc_get_class_by_name("SignalException");
  mrbc_raise(vm, cls, "SIGTSTP");
}

static void
c_machine_check_signal(mrbc_vm *vm, mrbc_value *v, int argc)
{
  io_raw_bang(true);
  Machine_tud_task();
  io_cooked_bang();
  if (sigint_status == MACHINE_SIGINT_RECEIVED) {
    sigint_status = MACHINE_SIG_NONE;
    raise_interrupt(vm);
    return;
  }
  if (sigint_status == MACHINE_SIGTSTP_RECEIVED) {
    sigint_status = MACHINE_SIG_NONE;
    raise_sigtstp(vm);
    return;
  }
  SET_NIL_RETURN();
}

/* Like check_signal but returns the pending signal as a symbol (:INT / :TSTP)
 * instead of raising Interrupt / SignalException. Lets a waiter (e.g. the
 * shell's JobControl.wait loop) handle Ctrl-C / Ctrl-Z with plain control flow
 * rather than rescuing exceptions. */
static void
c_machine_poll_signal(mrbc_vm *vm, mrbc_value *v, int argc)
{
  io_raw_bang(true);
  Machine_tud_task();
  io_cooked_bang();
  if (sigint_status == MACHINE_SIGINT_RECEIVED) {
    sigint_status = MACHINE_SIG_NONE;
    SET_RETURN(mrbc_symbol_value(mrbc_str_to_symid("INT")));
    return;
  }
  if (sigint_status == MACHINE_SIGTSTP_RECEIVED) {
    sigint_status = MACHINE_SIG_NONE;
    SET_RETURN(mrbc_symbol_value(mrbc_str_to_symid("TSTP")));
    return;
  }
  SET_NIL_RETURN();
}

/* gets/getc read stdin through the HAL so Ctrl-C (byte 0x03) and the
 * pseudo-SIGINT set by the stdin reader become Interrupt. Compiled on
 * every platform; on POSIX they are wired to bareword Kernel#gets/#getc
 * (see mrblib/kernel.rb) so posix-io keeps handling file IO. */
static void
c_gets(mrbc_vm *vm, mrbc_value *v, int argc)
{
  mrbc_value str = mrbc_string_new(vm, NULL, 0);
  char buf[2];
  buf[1] = '\0';
  while (true) {
    int c = picorb_hal_getchar();
    if (c == 3) {
      raise_interrupt(vm);
      return;
#if defined(PICORB_PLATFORM_POSIX)
    } else if (c == 26) {
      raise_sigtstp(vm);
      return;
#endif
    } else if (c == HAL_GETCHAR_EOF) {
      if (str.string->size == 0) {
        SET_NIL_RETURN();
        return;
      }
      break;
    } else if (0 <= c) {
      buf[0] = (char)c;
      mrbc_string_append_cstr(&str, buf);
      if (c == '\n' || c == '\r') {
        break;
      }
#if defined(PICORB_PLATFORM_POSIX)
    } else {
      /* HAL_GETCHAR_NODATA: yield so we do not busy-spin while the stdin
       * reader thread fills the ring buffer. */
      Machine_busy_wait_ms(1);
#endif
    }
  }
  SET_RETURN(str);
}

static void
c_getc(mrbc_vm *vm, mrbc_value *v, int argc)
{
  c_gets(vm, v, argc);
  mrbc_value str = v[0];
  if (1 < str.string->size) {
    mrbc_realloc(vm, str.string->data, 1);
    str.string->size = 1;
  }
}

#if !defined(PICORB_PLATFORM_POSIX)

static void
c_io_read(mrbc_vm *vm, mrbc_value *v, int argc)
{
  if (argc > 1) {
    mrbc_raise(vm, MRBC_CLASS(ArgumentError), "wrong number of arguments");
    return;
  }
  if (argc == 1) {
    int len = GET_INT_ARG(1);
    if (len < 0) {
      mrbc_raise(vm, MRBC_CLASS(ArgumentError), "negative length");
      return;
    }
    if (len == 0) {
      SET_RETURN(mrbc_string_new(vm, NULL, 0));
      return;
    }
    /* Read exactly len bytes (or until EOF) */
    uint8_t buf[len];
    int i;
    for (i = 0; i < len; ) {
      int c = picorb_hal_getchar();
      if (c == 3) {
        raise_interrupt(vm);
        return;
      } else if (c == HAL_GETCHAR_EOF) {
        break;
      } else if (0 <= c) {
        buf[i++] = (uint8_t)c;
      }
    }
    mrbc_value str = mrbc_string_new(vm, buf, i);
    SET_RETURN(str);
    return;
  }
  /* No argument: read until EOF */
  mrbc_value str = mrbc_string_new(vm, NULL, 0);
  char buf[2];
  buf[1] = '\0';
  while (true) {
    int c = picorb_hal_getchar();
    if (c == 3) {
      raise_interrupt(vm);
      return;
    } else if (c == HAL_GETCHAR_EOF) {
      break;
    } else if (0 <= c) {
      buf[0] = (char)c;
      mrbc_string_append_cstr(&str, buf);
    }
  }
  SET_RETURN(str);
}

static void
c_io_write(mrbc_vm *vm, mrbc_value *v, int argc)
{
  if (argc != 1) {
    mrbc_raise(vm, MRBC_CLASS(ArgumentError), "wrong number of arguments");
    return;
  }

  mrbc_value *arg = &v[1];
  const char *str;
  int len;

  if (arg->tt == MRBC_TT_STRING) {
    str = (const char *)arg->string->data;
    len = arg->string->size;
  } else {
    // For non-string, just use mrbc_print_sub which handles conversion
    // This is simpler and avoids calling to_s which might be implemented in Ruby
    SET_INT_RETURN(0);
    return;
  }

  // Get the fd from the IO instance
  // Assume fd is stored in @fd instance variable
  mrbc_value fd_val = mrbc_instance_getiv(&v[0], mrbc_str_to_symid("fd"));
  int fd = 1; // default to stdout
  if (fd_val.tt == MRBC_TT_FIXNUM) {
    fd = fd_val.i;
  }

  int written = picorb_hal_write(fd, str, len);
  SET_INT_RETURN(written);
}
#endif


void
mrbc_machine_init(mrbc_vm *vm)
{
  mrbc_class *module_Machine = mrbc_define_module(vm, "Machine");

  mrbc_define_method(vm, module_Machine, "tud_task", c_Machine_tud_task);
  mrbc_define_method(vm, module_Machine, "tud_mounted?", c_Machine_tud_mounted_q);
  mrbc_define_method(vm, module_Machine, "bootsel_pressed?", c_Machine_bootsel_pressed_q);

  mrbc_define_method(vm, module_Machine, "delay_ms", c_Machine_delay_ms);
  mrbc_define_method(vm, module_Machine, "busy_wait_ms", c_Machine_busy_wait_ms);
  /* The C halves of Machine.sleep (the Ruby method lives in mrblib).
   * mruby/c has no runtime method privacy; the underscore is the
   * convention. */
  mrbc_define_method(vm, module_Machine, "_sleep_timer", c_Machine__sleep_timer);
  mrbc_define_method(vm, module_Machine, "_sleep_gpio", c_Machine__sleep_gpio);
  mrbc_define_method(vm, module_Machine, "unique_id", c_Machine_unique_id);
  mrbc_define_method(vm, module_Machine, "read_memory", c_Machine_read_memory);
  mrbc_define_method(vm, module_Machine, "stack_usage", c_Machine_stack_usage);

  mrbc_define_method(vm, module_Machine, "set_hwclock", c_Machine_set_hwclock);
  mrbc_define_method(vm, module_Machine, "get_hwclock", c_Machine_get_hwclock);
  mrbc_define_method(vm, module_Machine, "uptime_us", c_Machine_uptime_us);
  mrbc_define_method(vm, module_Machine, "board_millis", c_Machine_board_millis);
  mrbc_define_method(vm, module_Machine, "uptime_formatted", c_Machine_uptime_formatted);

  mrbc_define_method(vm, module_Machine, "exit", c_Machine_exit);
  mrbc_define_method(vm, module_Machine, "_reboot", c_Machine__reboot);
  mrbc_define_method(vm, module_Machine, "_reboot_to_bootloader", c_Machine__reboot_to_bootloader);
  mrbc_define_method(vm, module_Machine, "debug_puts", c_Machine_debug_puts);
  mrbc_define_method(vm, module_Machine, "check_signal", c_machine_check_signal);
  mrbc_define_method(vm, module_Machine, "poll_signal", c_machine_poll_signal);

#if !defined(PICORB_PLATFORM_POSIX)
  mrbc_class *class_IO = mrbc_define_class(vm, "IO", mrbc_class_object);
  mrbc_define_method(vm, class_IO, "read", c_io_read);
  mrbc_define_method(vm, class_IO, "gets", c_gets);
  mrbc_define_method(vm, class_IO, "getc", c_getc);
  mrbc_define_method(vm, class_IO, "write", c_io_write);
  /*
   * puts, print are implemented in mrblib/io.rb using write method
   * p is implemented in mrblib/kernel.rb
   */
#else
  /* POSIX keeps posix-io for general IO (files), but stdin must be read
   * through the HAL ring buffer so Ctrl-C becomes Interrupt. mrblib/kernel.rb
   * wires these onto bareword Kernel#gets/#getc. */
  mrbc_define_method(vm, module_Machine, "_stdin_gets", c_gets);
  mrbc_define_method(vm, module_Machine, "_stdin_getc", c_getc);
#endif
}
