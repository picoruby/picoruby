#include <mrubyc.h>

#define GETIV(str)       mrbc_instance_getiv(&v[0], mrbc_str_to_symid(#str))
/* pin_num() raises before it returns a negative value */
#define PIN_OR_RETURN(name, value) \
  int name = pin_num(vm, value); \
  if (name < 0) return

/*
 * The HAL takes the pin as a uint8_t, so check the range here, before a
 * larger or a negative number is narrowed.
 */
static int
pin_num(mrbc_vm *vm, mrbc_value pin)
{
  switch (mrbc_type(pin)) {
    case MRBC_TT_INTEGER: {
      if (0 <= pin.i && pin.i <= UINT8_MAX) return (int)pin.i;
      break;
    }
    case MRBC_TT_STRING: {
      int n = GPIO_pin_num_from_char(pin.string->data);
      if (0 <= n && n <= UINT8_MAX) return n;
      break;
    }
    case MRBC_TT_SYMBOL: {
      int n = GPIO_pin_num_from_char((const uint8_t *)mrbc_symid_to_str(pin.i));
      if (0 <= n && n <= UINT8_MAX) return n;
      break;
    }
    default:
      break;
  }
  mrbc_raise(vm, MRBC_CLASS(ArgumentError), "Wrong GPIO pin value");
  return -1;
}

/*
 * GPIO._init(pin)
 */
static void
c__init(mrbc_vm *vm, mrbc_value *v, int argc)
{
  PIN_OR_RETURN(pin_number, v[1]);
  if (GPIO_init((uint8_t)pin_number) < 0) {
    mrbc_raisef(vm, MRBC_CLASS(ArgumentError), "No such GPIO pin: %d", pin_number);
    return;
  }
  SET_INT_RETURN(0);
}

/*
 * GPIO.set_function_at(pin, function)
 */
static void
c_set_function_at(mrbc_vm *vm, mrbc_value *v, int argc)
{
  PIN_OR_RETURN(pin_number, v[1]);
  GPIO_set_function(pin_number, GET_INT_ARG(2));
  SET_INT_RETURN(0);
}


/*
 * GPIO.set_dir_at(pin, dir)
 */
static void
c_set_dir_at(mrbc_vm *vm, mrbc_value *v, int argc)
{
  PIN_OR_RETURN(pin_number, v[1]);
  GPIO_set_dir(pin_number, GET_INT_ARG(2));
  SET_INT_RETURN(0);
}

/*
 * GPIO.open_drain_at(pin)
 */
static void
c_open_drain_at(mrbc_vm *vm, mrbc_value *v, int argc)
{
  PIN_OR_RETURN(pin_number, v[1]);
  GPIO_open_drain(pin_number);
  SET_INT_RETURN(0);
}

/*
 * GPIO.pull_up_at(pin)
 */
static void
c_pull_up_at(mrbc_vm *vm, mrbc_value *v, int argc)
{
  PIN_OR_RETURN(pin_number, v[1]);
  GPIO_pull_up(pin_number);
  SET_INT_RETURN(0);
}

/*
 * GPIO.pull_down_at(pin)
 */
static void
c_pull_down_at(mrbc_vm *vm, mrbc_value *v, int argc)
{
  PIN_OR_RETURN(pin_number, v[1]);
  GPIO_pull_down(pin_number);
  SET_INT_RETURN(0);
}

/*
 * GPIO.high_at?(pin)
 */
static void
c_high_at_q(mrbc_vm *vm, mrbc_value *v, int argc)
{
  PIN_OR_RETURN(pin_number, v[1]);
  if (GPIO_read(pin_number) == 0) {
    SET_FALSE_RETURN();
  } else {
    SET_TRUE_RETURN();
  }
}

/*
 * GPIO.high?(pin)
 */
static void
c_high_q(mrbc_vm *vm, mrbc_value *v, int argc)
{
  PIN_OR_RETURN(pin_number, GETIV(pin));
  if (GPIO_read(pin_number) == 0) {
    SET_FALSE_RETURN();
  } else {
    SET_TRUE_RETURN();
  }
}

/*
 * GPIO.low_at?(pin)
 */
static void
c_low_at_q(mrbc_vm *vm, mrbc_value *v, int argc)
{
  PIN_OR_RETURN(pin_number, v[1]);
  if (GPIO_read(pin_number) == 0) {
    SET_TRUE_RETURN();
  } else {
    SET_FALSE_RETURN();
  }
}

/*
 * GPIO.low?(pin)
 */
static void
c_low_q(mrbc_vm *vm, mrbc_value *v, int argc)
{
  PIN_OR_RETURN(pin_number, GETIV(pin));
  if (GPIO_read(pin_number) == 0) {
    SET_TRUE_RETURN();
  } else {
    SET_FALSE_RETURN();
  }
}

/*
 * GPIO.read_at(pin)
 */
static void
c_read_at(mrbc_vm *vm, mrbc_value *v, int argc)
{
  PIN_OR_RETURN(pin_number, v[1]);
  SET_INT_RETURN(GPIO_read(pin_number));
}

/*
 * GPIO.read(pin)
 */
static void
c_read(mrbc_vm *vm, mrbc_value *v, int argc)
{
  PIN_OR_RETURN(pin_number, GETIV(pin));
  SET_INT_RETURN(GPIO_read(pin_number));
}

/*
 * GPIO.write_at(pin, val)
 */
static void
c_write_at(mrbc_vm *vm, mrbc_value *v, int argc)
{
  if (v[2].tt != MRBC_TT_INTEGER) {
    mrbc_raise(vm, MRBC_CLASS(ArgumentError), "Wrong value. 0 and 1 are only valid");
    return;
  }
  PIN_OR_RETURN(pin_number, v[1]);
  GPIO_write(pin_number, GET_INT_ARG(2));
  SET_INT_RETURN(0);
}

/*
 * GPIO#write(val)
 */
static void
c_write(mrbc_vm *vm, mrbc_value *v, int argc)
{
  if (v[1].tt != MRBC_TT_INTEGER) {
    mrbc_raise(vm, MRBC_CLASS(ArgumentError), "Wrong value. 0 and 1 are only valid");
    return;
  }
  PIN_OR_RETURN(pin_number, GETIV(pin));
  GPIO_write(pin_number, GET_INT_ARG(1));
  SET_INT_RETURN(0);
}

#define SET_CLASS_CONST(cls, cst) \
  mrbc_set_class_const(mrbc_class_##cls, mrbc_str_to_symid(#cst), &mrbc_integer_value(cst))

void
mrbc_gpio_init(mrbc_vm *vm)
{
  mrbc_class *mrbc_class_GPIO = mrbc_define_class(vm, "GPIO", mrbc_class_object);

  SET_CLASS_CONST(GPIO, IN);
  SET_CLASS_CONST(GPIO, OUT);
  SET_CLASS_CONST(GPIO, HIGH_Z);
  SET_CLASS_CONST(GPIO, PULL_UP);
  SET_CLASS_CONST(GPIO, PULL_DOWN);
  SET_CLASS_CONST(GPIO, OPEN_DRAIN);
  SET_CLASS_CONST(GPIO, ALT);

  mrbc_define_method(vm, mrbc_class_GPIO, "_init", c__init);
  mrbc_define_method(vm, mrbc_class_GPIO, "set_function_at", c_set_function_at);
  mrbc_define_method(vm, mrbc_class_GPIO, "set_dir_at", c_set_dir_at);
  mrbc_define_method(vm, mrbc_class_GPIO, "pull_up_at", c_pull_up_at);
  mrbc_define_method(vm, mrbc_class_GPIO, "pull_down_at", c_pull_down_at);
  mrbc_define_method(vm, mrbc_class_GPIO, "open_drain_at", c_open_drain_at);
  mrbc_define_method(vm, mrbc_class_GPIO, "high_at?", c_high_at_q);
  mrbc_define_method(vm, mrbc_class_GPIO, "high?", c_high_q);
  mrbc_define_method(vm, mrbc_class_GPIO, "low_at?", c_low_at_q);
  mrbc_define_method(vm, mrbc_class_GPIO, "low?", c_low_q);
  mrbc_define_method(vm, mrbc_class_GPIO, "read_at", c_read_at);
  mrbc_define_method(vm, mrbc_class_GPIO, "read", c_read);
  mrbc_define_method(vm, mrbc_class_GPIO, "write_at", c_write_at);
  mrbc_define_method(vm, mrbc_class_GPIO, "write", c_write);
}

