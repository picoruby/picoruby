#include <mruby.h>
#include <mruby/presym.h>
#include <mruby/variable.h>
#include <mruby/string.h>

/* @pin holds what GPIO.new got: a number, or a name that the port resolves */
#define IVPINNUM()    pin_num_from_value(mrb, mrb_iv_get(mrb, self, MRB_IVSYM(pin)))

/*
 * The HAL takes the pin as a uint8_t, so check the range here, before a
 * larger or a negative number is narrowed.
 */
static int
pin_num_from_value(mrb_state *mrb, mrb_value pin)
{
  mrb_int pin_number;
  switch (mrb_type(pin)) {
    case MRB_TT_INTEGER: {
      pin_number = mrb_integer(pin);
      break;
    }
    case MRB_TT_STRING: {
      pin_number = GPIO_pin_num_from_char((const uint8_t *)RSTRING_PTR(pin));
      break;
    }
    case MRB_TT_SYMBOL: {
      pin_number = GPIO_pin_num_from_char((const uint8_t *)mrb_sym_name(mrb, mrb_symbol(pin)));
      break;
    }
    default:
      pin_number = -1;
  }
  if (pin_number < 0 || UINT8_MAX < pin_number) {
    if (mrb_integer_p(pin)) {
      mrb_raisef(mrb, E_ARGUMENT_ERROR, "No such GPIO pin: %v", pin);
    }
    mrb_raisef(mrb, E_ARGUMENT_ERROR, "Wrong GPIO pin name: %v", pin);
  }
  return (int)pin_number;
}

/* The pin of a class method: its first argument */
static int
pin_num(mrb_state *mrb, int *opt_value)
{
  mrb_value pin;
  if (opt_value) {
    /* "i" stores an mrb_int, which is 64-bit with MRB_INT64: never hand it
     * an int* directly (that overruns the caller's stack variable). */
    mrb_int value;
    mrb_get_args(mrb, "oi", &pin, &value);
    *opt_value = (int)value;
  } else {
    mrb_get_args(mrb, "o", &pin);
  }
  return pin_num_from_value(mrb, pin);
}

/*
 * GPIO._init(pin)
 */
static mrb_value
mrb__init(mrb_state *mrb, mrb_value self)
{
  int pin_number = pin_num(mrb, NULL);
  if (GPIO_init((uint8_t)pin_number) < 0) {
    mrb_raisef(mrb, E_ARGUMENT_ERROR, "No such GPIO pin: %d", pin_number);
  }
  return mrb_int_value(mrb, 0);
}

/*
 * GPIO.set_function_at(pin, function)
 */
static mrb_value
mrb_s_set_function_at(mrb_state *mrb, mrb_value klass)
{
  int pin_number, alt_function;
  pin_number = pin_num(mrb, &alt_function);
  GPIO_set_function(pin_number, alt_function);
  return mrb_int_value(mrb, 0);
}


/*
 * GPIO.set_dir_at(pin, dir)
 */
static mrb_value
mrb_s_set_dir_at(mrb_state *mrb, mrb_value klass)
{
  int pin_number, flags;
  pin_number = pin_num(mrb, &flags);
  GPIO_set_dir(pin_number, flags);
  return mrb_int_value(mrb, 0);
}

/*
 * GPIO.open_drain_at(pin)
 */
static mrb_value
mrb_s_open_drain_at(mrb_state *mrb, mrb_value klass)
{
  GPIO_open_drain(pin_num(mrb, NULL));
  return mrb_int_value(mrb, 0);
}

/*
 * GPIO.pull_up_at(pin)
 */
static mrb_value
mrb_s_pull_up_at(mrb_state *mrb, mrb_value klass)
{
  GPIO_pull_up(pin_num(mrb, NULL));
  return mrb_int_value(mrb, 0);
}

/*
 * GPIO.pull_down_at(pin)
 */
static mrb_value
mrb_s_pull_down_at(mrb_state *mrb, mrb_value klass)
{
  GPIO_pull_down(pin_num(mrb, NULL));
  return mrb_int_value(mrb, 0);
}

/*
 * GPIO.high_at?(pin)
 */
static mrb_value
mrb_s_high_at_p(mrb_state *mrb, mrb_value klass)
{
  if (GPIO_read(pin_num(mrb, NULL)) == 0) {
    return mrb_false_value();
  } else {
    return mrb_true_value();
  }
}

/*
 * GPIO.low_at?(pin)
 */
static mrb_value
mrb_s_low_at_p(mrb_state *mrb, mrb_value klass)
{
  if (GPIO_read(pin_num(mrb, NULL)) == 0) {
    return mrb_true_value();
  } else {
    return mrb_false_value();
  }
}

/*
 * GPIO.read_at(pin)
 */
static mrb_value
mrb_s_read_at(mrb_state *mrb, mrb_value klass)
{
  mrb_int pin_number;
  pin_number = pin_num(mrb, NULL);
  return mrb_int_value(mrb, GPIO_read(pin_number));
}

/*
 * GPIO.write_at(pin, val)
 */
static mrb_value
mrb_s_write_at(mrb_state *mrb, mrb_value klass)
{
  int pin_number, value;
  pin_number = pin_num(mrb, &value);
  if (value != 0 && value != 1) {
    mrb_raise(mrb, E_ARGUMENT_ERROR, "Wrong value. 0 and 1 are only valid");
  }
  GPIO_write(pin_number, value);
  return mrb_int_value(mrb, 0);
}

/*
 * GPIO.high?(pin)
 */
static mrb_value
mrb_high_p(mrb_state *mrb, mrb_value self)
{
  if (GPIO_read(IVPINNUM()) == 0) {
    return mrb_false_value();
  } else {
    return mrb_true_value();
  }
}

/*
 * GPIO.low?(pin)
 */
static mrb_value
mrb_low_p(mrb_state *mrb, mrb_value self)
{
  if (GPIO_read(IVPINNUM()) == 0) {
    return mrb_true_value();
  } else {
    return mrb_false_value();
  }
}

/*
 * GPIO.read(pin)
 */
static mrb_value
mrb_read(mrb_state *mrb, mrb_value self)
{
  return mrb_int_value(mrb, GPIO_read(IVPINNUM()));
}

/*
 * GPIO#write(val)
 */
static mrb_value
mrb_write(mrb_state *mrb, mrb_value self)
{
  mrb_int value;
  mrb_get_args(mrb, "i", &value);
  if (value != 0 && value != 1) {
    mrb_raise(mrb, E_ARGUMENT_ERROR, "Wrong value. 0 and 1 are only valid");
  }
  GPIO_write(IVPINNUM(), value);
  return mrb_int_value(mrb, 0);
}


void
mrb_picoruby_gpio_gem_init(mrb_state* mrb)
{
  struct RClass *class_GPIO = mrb_define_class_id(mrb, MRB_SYM(GPIO), mrb->object_class);

  mrb_define_const_id(mrb, class_GPIO, MRB_SYM(IN), mrb_int_value(mrb, IN));
  mrb_define_const_id(mrb, class_GPIO, MRB_SYM(OUT), mrb_int_value(mrb, OUT));
  mrb_define_const_id(mrb, class_GPIO, MRB_SYM(HIGH_Z), mrb_int_value(mrb, HIGH_Z));
  mrb_define_const_id(mrb, class_GPIO, MRB_SYM(PULL_UP), mrb_int_value(mrb, PULL_UP));
  mrb_define_const_id(mrb, class_GPIO, MRB_SYM(PULL_DOWN), mrb_int_value(mrb, PULL_DOWN));
  mrb_define_const_id(mrb, class_GPIO, MRB_SYM(OPEN_DRAIN), mrb_int_value(mrb, OPEN_DRAIN));
  mrb_define_const_id(mrb, class_GPIO, MRB_SYM(ALT), mrb_int_value(mrb, ALT));

  mrb_define_method_id(mrb, class_GPIO, MRB_SYM(_init), mrb__init, MRB_ARGS_REQ(1));
  mrb_define_class_method_id(mrb, class_GPIO, MRB_SYM(set_function_at), mrb_s_set_function_at, MRB_ARGS_REQ(2));
  mrb_define_class_method_id(mrb, class_GPIO, MRB_SYM(set_dir_at), mrb_s_set_dir_at, MRB_ARGS_REQ(2));
  mrb_define_class_method_id(mrb, class_GPIO, MRB_SYM(pull_up_at), mrb_s_pull_up_at, MRB_ARGS_REQ(1));
  mrb_define_class_method_id(mrb, class_GPIO, MRB_SYM(pull_down_at), mrb_s_pull_down_at, MRB_ARGS_REQ(1));
  mrb_define_class_method_id(mrb, class_GPIO, MRB_SYM(open_drain_at), mrb_s_open_drain_at, MRB_ARGS_REQ(1));
  mrb_define_class_method_id(mrb, class_GPIO, MRB_SYM_Q(high_at), mrb_s_high_at_p, MRB_ARGS_REQ(1));
  mrb_define_class_method_id(mrb, class_GPIO, MRB_SYM_Q(low_at), mrb_s_low_at_p, MRB_ARGS_REQ(1));
  mrb_define_class_method_id(mrb, class_GPIO, MRB_SYM(read_at), mrb_s_read_at, MRB_ARGS_REQ(1));
  mrb_define_class_method_id(mrb, class_GPIO, MRB_SYM(write_at), mrb_s_write_at, MRB_ARGS_REQ(2));
  mrb_define_method_id(mrb, class_GPIO, MRB_SYM_Q(high), mrb_high_p, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_GPIO, MRB_SYM_Q(low), mrb_low_p, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_GPIO, MRB_SYM(read), mrb_read, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_GPIO, MRB_SYM(write), mrb_write, MRB_ARGS_REQ(1));
}

void
mrb_picoruby_gpio_gem_final(mrb_state* mrb)
{
}
