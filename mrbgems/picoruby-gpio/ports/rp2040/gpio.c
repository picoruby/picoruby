#include <stdint.h>
#include <stdbool.h>
#include "hardware/gpio.h"

#include "../../include/gpio.h"

int
GPIO_pin_num_from_char(const uint8_t *str)
{
  /* Not supported */
  return -1;
}

int
GPIO_init(uint8_t pin)
{
  // The pico-sdk indexes the bank registers by pin without a check in
  // release builds.
  if (NUM_BANK0_GPIOS <= pin) return -1;
  gpio_init(pin);
  // gpio_init keeps the pulls from the chip reset or from the R2P2 startup.
  // Start without pulls, so that IN floats.
  gpio_disable_pulls(pin);
  return 0;
}

void
GPIO_set_dir(uint8_t pin, uint8_t dir)
{
  switch (dir) {
    case (IN):
      gpio_set_dir(pin, false);
      gpio_set_input_enabled(pin, true);
      break;
    case (OUT):
      gpio_set_input_enabled(pin, true);
      gpio_set_dir(pin, true);
      break;
    case (HIGH_Z):
      // Also turn off the input buffer. On RP2350 A2 the pin leaks current
      // while the buffer is on (erratum RP2350-E9).
      gpio_set_dir(pin, false);
      gpio_set_input_enabled(pin, false);
      gpio_disable_pulls(pin);
      break;
  }
}

void
GPIO_open_drain(uint8_t pin)
{
  /* Not supported */
}

void
GPIO_pull_up(uint8_t pin)
{
  gpio_pull_up(pin);
}

void
GPIO_pull_down(uint8_t pin)
{
  gpio_pull_down(pin);
}

int
GPIO_read(uint8_t pin)
{
  return gpio_get(pin);
}

void
GPIO_write(uint8_t pin, uint8_t val)
{
  gpio_put(pin, val == 1);
}

void
GPIO_set_function(uint8_t pin, uint8_t function)
{
  gpio_set_function(pin, function);
}

