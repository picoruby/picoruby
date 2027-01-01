#include <mrubyc.h>
#include "../include/watchdog.h"

/*
 * Map a refusal to an exception. Shaped after machine_sleep_raised in
 * picoruby-machine: returns true when it raised, so the caller leaves
 * without setting a return value.
 */
static bool
watchdog_raised(mrbc_vm *vm, int status)
{
  switch (status) {
    case WATCHDOG_ERROR_NONE:
      return false;
    case WATCHDOG_ERROR_UNSUPPORTED:
      mrbc_raise(vm, MRBC_CLASS(NotImplementedError),
                 "the watchdog cannot be stopped on this platform");
      return true;
    case WATCHDOG_ERROR_INVALID_VALUE:
      mrbc_raise(vm, MRBC_CLASS(ArgumentError), "delay_ms out of range");
      return true;
    case WATCHDOG_ERROR_ALREADY_ON:
      mrbc_raise(vm, MRBC_CLASS(RuntimeError),
                 "the watchdog is running and cannot be reconfigured");
      return true;
    default:
      mrbc_raise(vm, MRBC_CLASS(RuntimeError), "watchdog error");
      return true;
  }
}

/* A delay_ms that the port's uint32_t can hold. */
static bool
delay_ms_in_range(mrbc_int_t delay_ms)
{
  return 0 <= delay_ms && (uint64_t)delay_ms <= UINT32_MAX;
}

static void
c_Watchdog_enable(mrbc_vm *vm, mrbc_value *v, int argc)
{
  if (argc < 1 || 2 < argc) {
    mrbc_raise(vm, MRBC_CLASS(ArgumentError), "wrong number of arguments. expected 1..2");
    return;
  }
  if (v[1].tt != MRBC_TT_INTEGER) {
    mrbc_raise(vm, MRBC_CLASS(TypeError), "wrong argument type. expected Integer");
    return;
  }
  bool pause_on_debug = true;
  if (argc == 2) {
    if (v[2].tt == MRBC_TT_FALSE) {
      pause_on_debug = false;
    } else if (v[2].tt != MRBC_TT_TRUE) {
      mrbc_raise(vm, MRBC_CLASS(TypeError), "wrong argument type. expected Boolean");
      return;
    }
  }
  if (!delay_ms_in_range(GET_INT_ARG(1))) {
    mrbc_raise(vm, MRBC_CLASS(ArgumentError), "delay_ms out of range");
    return;
  }
  if (watchdog_raised(vm, Watchdog_enable((uint32_t)GET_INT_ARG(1), pause_on_debug))) {
    return;
  }
  SET_INT_RETURN(0);
}

static void
c_Watchdog_disable(mrbc_vm *vm, mrbc_value *v, int argc)
{
  if (watchdog_raised(vm, Watchdog_disable())) {
    return;
  }
  SET_INT_RETURN(0);
}

static void
c_Watchdog_reboot(mrbc_vm *vm, mrbc_value *v, int argc)
{
  if (argc != 1) {
    mrbc_raise(vm, MRBC_CLASS(ArgumentError), "wrong number of arguments. expected 1");
    return;
  }
  if (v[1].tt != MRBC_TT_INTEGER) {
    mrbc_raise(vm, MRBC_CLASS(TypeError), "wrong argument type. expected Integer");
    return;
  }
  if (!delay_ms_in_range(GET_INT_ARG(1))) {
    mrbc_raise(vm, MRBC_CLASS(ArgumentError), "delay_ms out of range");
    return;
  }
  int ms = GET_INT_ARG(1);
  console_printf("\nRebooting in %d ms\n", ms);
  Watchdog_reboot(ms);
  SET_NIL_RETURN();
}

/*
 * @params cycles:
 *   This needs to be a divider that when applied to the XOSC input, produces a 1MHz clock.
 *   So if the XOSC is 12MHz, this will need to be 12.
 *   https://www.raspberrypi.com/documentation/pico-sdk/hardware.html#rpip83c5a856f501a38e7382
 */
static void
c_Watchdog_start_tick(mrbc_vm *vm, mrbc_value *v, int argc)
{
  if (argc != 1 ) {
    mrbc_raise(vm, MRBC_CLASS(ArgumentError), "wrong number of arguments. expected 1");
    return;
  }
  if (v[1].tt != MRBC_TT_INTEGER) {
    mrbc_raise(vm, MRBC_CLASS(TypeError), "wrong argument type. expected Integer");
    return;
  }
  Watchdog_start_tick(GET_INT_ARG(1));
  SET_INT_RETURN(0);
}

/*
 * alias feed
 */
static void
c_Watchdog_update(mrbc_vm *vm, mrbc_value *v, int argc)
{
  Watchdog_update();
  SET_INT_RETURN(0);
}

static void
c_Watchdog_caused_reboot_q(mrbc_vm *vm, mrbc_value *v, int argc)
{
  if (Watchdog_caused_reboot()) {
    SET_TRUE_RETURN();
  } else {
    SET_FALSE_RETURN();
  }
}

static void
c_Watchdog_enable_caused_reboot_q(mrbc_vm *vm, mrbc_value *v, int argc)
{
  if (Watchdog_enable_caused_reboot()) {
    SET_TRUE_RETURN();
  } else {
    SET_FALSE_RETURN();
  }
}

static void
c_Watchdog_get_count(mrbc_vm *vm, mrbc_value *v, int argc)
{
  SET_INT_RETURN(Watchdog_get_count());
}

void
mrbc_watchdog_init(mrbc_vm *vm)
{
  mrbc_class *mrbc_class_Watchdog = mrbc_define_class(vm, "Watchdog", mrbc_class_object);

  mrbc_define_method(vm, mrbc_class_Watchdog, "enable", c_Watchdog_enable);
  mrbc_define_method(vm, mrbc_class_Watchdog, "disable", c_Watchdog_disable);
  mrbc_define_method(vm, mrbc_class_Watchdog, "reboot", c_Watchdog_reboot);
  mrbc_define_method(vm, mrbc_class_Watchdog, "start_tick", c_Watchdog_start_tick);
  mrbc_define_method(vm, mrbc_class_Watchdog, "update", c_Watchdog_update);
  mrbc_define_method(vm, mrbc_class_Watchdog, "feed", c_Watchdog_update);
  mrbc_define_method(vm, mrbc_class_Watchdog, "caused_reboot?", c_Watchdog_caused_reboot_q);
  mrbc_define_method(vm, mrbc_class_Watchdog, "enable_caused_reboot?", c_Watchdog_enable_caused_reboot_q);
  mrbc_define_method(vm, mrbc_class_Watchdog, "get_count", c_Watchdog_get_count);
}


