# picoruby-gpio

GPIO (General Purpose Input/Output) library for PicoRuby.

## Usage

```ruby
# Output mode
led = GPIO.new(25, GPIO::OUT)
led.write(1)  # HIGH
led.write(0)  # LOW

# Input mode with pull-up
button = GPIO.new(15, GPIO::IN | GPIO::PULL_UP)
if button.high?
  puts "Button is HIGH"
end

# Class methods (without GPIO instance)
GPIO.write_at(25, 1)
value = GPIO.read_at(15)
```

## API

### Constants

- `GPIO::IN` - Input mode. The pin floats unless you add a pull flag (see [Pull Resistors](#pull-resistors))
- `GPIO::OUT` - Output mode
- `GPIO::HIGH_Z` - High impedance mode. You cannot read the pin in this mode (see [High Impedance Mode](#high-impedance-mode))
- `GPIO::PULL_UP` - Enable pull-up resistor
- `GPIO::PULL_DOWN` - Enable pull-down resistor
- `GPIO::OPEN_DRAIN` - Open drain mode
- `GPIO::ALT` - Alternate function mode

### Instance Methods

- `GPIO.new(pin, flags, alt_function = nil)` - Initialize GPIO pin. Raises `ArgumentError` if the board has no such pin
- `write(value)` - Write 0 or 1 to the pin
- `read()` - Read pin value (returns 0 or 1)
- `high?()` - Check if pin is HIGH
- `low?()` - Check if pin is LOW
- `setmode(flags, alt_function = nil)` - Change pin mode

### Class Methods

- `GPIO.read_at(pin)` - Read pin value without creating instance
- `GPIO.write_at(pin, value)` - Write to pin without creating instance
- `GPIO.high_at?(pin)` - Check if pin is HIGH
- `GPIO.low_at?(pin)` - Check if pin is LOW

## Pull Resistors

A pull resistor is a weak resistor in the chip.
`GPIO::PULL_UP` connects the pin to the supply voltage through this resistor.
`GPIO::PULL_DOWN` connects the pin to GND through this resistor.

`GPIO.new` enables only the pull resistor that the flags specify.
Without a pull flag, `GPIO.new` disables both pull resistors.

| Flags                         | Pull-up | Pull-down | Level of an unconnected pin |
|-------------------------------|---------|-----------|-----------------------------|
| `GPIO::IN`                    | off     | off       | not defined (the pin floats)|
| `GPIO::IN \| GPIO::PULL_UP`   | on      | off       | HIGH                        |
| `GPIO::IN \| GPIO::PULL_DOWN` | off     | on        | LOW                         |

Select the flags for the circuit:

- Use `GPIO::IN` for a device that drives the signal both HIGH and LOW, such as a sensor with a push-pull output.
- Use `GPIO::IN` for a circuit that has an external pull resistor.
- Use `GPIO::IN | GPIO::PULL_UP` for a switch between the pin and GND, or for an open-drain output.
- Use `GPIO::IN | GPIO::PULL_DOWN` for a switch between the pin and the supply voltage.

```ruby
# The sensor drives the pin HIGH and LOW
sensor = GPIO.new(16, GPIO::IN)

# The switch connects the pin to GND. The pin is LOW while the switch is on
button = GPIO.new(15, GPIO::IN | GPIO::PULL_UP)
```

`setmode` without a pull flag does not disable a pull resistor on RP2040 and RP2350.
To disable it, call `GPIO.new` again without a pull flag.

### RP2040 and RP2350: code for PicoRuby 4.0.5 or earlier

In PicoRuby 4.0.5 and earlier, `GPIO.new` did not change the pull resistors on RP2040 and RP2350.
Thus, `GPIO::IN` without a pull flag kept the pull resistor that was on before the call.
R2P2 enables these pull resistors at startup:

| GPIO                                 | Pull resistor at startup |
|--------------------------------------|--------------------------|
| 0, 1 (not in a debug build), 5 to 9  | pull-up                  |
| 2 to 4, 10 to 29                     | pull-down                |

In a debug build, R2P2 does not set GPIO 0 and 1.
On a board with WiFi, these pins are different:

- The R2P2 startup script enables the pull-up resistor on GPIO 22 (the default `TRIGGER_NMBLE` pin).
- The board connects some pins to the wireless chip, and its driver sets them. Do not use these pins.

In firmware other than R2P2, the default is the pull-down resistor, which the chip enables at reset.

These pull resistors now stay on only until the program calls `GPIO.new` for the pin.
This difference has an effect on these programs:

- A program that uses `GPIO::IN` alone for a switch.
  The pin now floats while the switch is off, and `read` can return 0 or 1.
- A program that uses `GPIO::IN` alone and expects a fixed level from an unconnected pin.
- A program that enables a pull resistor before it calls `GPIO.new` for the same pin.
  `GPIO.new` now disables that pull resistor.

Add the pull flag for the resistor in the table to keep the previous behavior:

```ruby
# PicoRuby 4.0.5 and earlier: GPIO 15 has the pull-down resistor
button = GPIO.new(15, GPIO::IN)

# All versions: GPIO 15 has the pull-down resistor
button = GPIO.new(15, GPIO::IN | GPIO::PULL_DOWN)
```

A program that already specifies `GPIO::PULL_UP` or `GPIO::PULL_DOWN` needs no change.

## High Impedance Mode

`GPIO::HIGH_Z` disconnects the pin from the chip.
It turns off these parts of the pin:

- The output driver
- The input buffer
- The pull resistors

`GPIO::IN` without a pull flag also has a high impedance, but its input buffer stays on.

| Flags          | Output driver | Input buffer | `read`               |
|----------------|---------------|--------------|----------------------|
| `GPIO::IN`     | off           | on           | the level of the pin |
| `GPIO::HIGH_Z` | off           | off          | not valid            |

On RP2040 and RP2350, `read` returns 0 in this mode, and the pin does not cause an interrupt.
On ESP32, `read` also returns 0 in this mode.
Call `setmode(GPIO::IN)` or `setmode(GPIO::OUT)` to use the pin again.
`GPIO::HIGH_Z` turns off the pull resistors, so add the pull flag again if you need it.
Do not combine `GPIO::HIGH_Z` with a pull flag.

## RP2350 A2: Erratum RP2350-E9

On the A2 stepping of RP2350, a pin can stay HIGH after the signal is removed.
A leakage current flows from the pin while the input is enabled and the voltage is between LOW and HIGH.
The internal pull-down resistor is too weak to pull the pin LOW against this current.
A signal source with a high output resistance can have the same problem.

For a switch, use `GPIO::PULL_UP` and connect the switch to GND.
If the circuit needs a pull-down, use an external resistor of 8.2 kohm or less.
Make sure that the signal source can drive this resistor.

If the signal source cannot drive this resistor, turn on the input buffer only while you read the pin:

```ruby
sensor = GPIO.new(16, GPIO::HIGH_Z)

while true
  sensor.setmode(GPIO::IN)
  value = sensor.read
  sensor.setmode(GPIO::HIGH_Z)
  puts "detected" if value == 1
  sleep_ms 200
end
```

This method works only if the signal stays at one level longer than the interval between two reads.

## nRF52 notes

- Pins accept the `P0.13` / `P1.02` spelling used by the datasheet and
  board silkscreens, as a String or a Symbol; `P0_13` works too, so a
  symbol needs no quoting. The two ports flatten into one range, so
  `P0.xx` is `xx` and `P1.xx` is `32 + xx`.
- `GPIO::OPEN_DRAIN` is honoured: the pin drives low and floats high, so
  an external pull-up sets the idle level. RP2040 has no open-drain drive
  mode and ignores the flag.
- `GPIO::ALT` has no effect. PIN_CNF has no function field; a peripheral
  claims a pin from its own side by writing the pin number into its PSEL
  register, so there is no per-pin mux for GPIO to set.
