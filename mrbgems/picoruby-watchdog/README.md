# picoruby-watchdog

Watchdog timer for PicoRuby - automatic reset if system hangs.

## Usage

```ruby
require 'watchdog'

# Enable watchdog with 5 second timeout
Watchdog.enable(5000)  # 5000ms = 5 seconds

# Main loop
loop do
  # Do work...

  # Feed watchdog to prevent reset
  Watchdog.feed

  sleep 1
end

# Disable watchdog
Watchdog.disable

# Check if watchdog caused last reboot
if Watchdog.caused_reboot?
  puts "System recovered from hang"
end
```

## API

### Methods

- `Watchdog.enable(delay_ms, pause_on_debug: false)` - Enable watchdog
  - System will reset if not fed within `delay_ms` milliseconds
  - `pause_on_debug`: Pause watchdog when debugger is attached
- `Watchdog.disable()` - Disable watchdog
- `Watchdog.feed()` - Feed watchdog (reset timer)
- `Watchdog.update(delay_ms)` - Update watchdog timeout
- `Watchdog.reboot(delay_ms)` - Trigger reboot after delay
- `Watchdog.caused_reboot?()` - Check if watchdog caused last reboot
- `Watchdog.enable_caused_reboot?()` - Check if enabled watchdog caused reboot
- `Watchdog.get_count()` - Get watchdog counter
- `Watchdog.start_tick(cycle)` - Start watchdog tick

### Constants

- `RP2040_MAX_ENABLE_MS` - Maximum enable time for RP2040 (platform-specific)

## Use Cases

- **System Reliability**: Auto-recover from software hangs
- **Embedded Systems**: Ensure long-running devices stay operational
- **Error Recovery**: Automatic reset on deadlock

## Notes

- Must call `feed()` periodically before timeout expires
- Typical timeout: 1-10 seconds depending on application
- RP2040 has maximum timeout limit
- Useful for unattended embedded systems
- Cannot be disabled once triggered reboot starts

### nRF52

- The WDT has no stop task. Once `enable` has run, `disable` raises
  `NotImplementedError`, and the watchdog must be fed until the next
  reset. Plan for that before enabling it. `disable` before `enable`
  does nothing.
- A soft reset such as `Machine.reboot` does not stop the WDT, so the
  board resets at the timeout unless the new boot feeds it. An `enable`
  with the same timeout and `pause_on_debug` as the running WDT feeds it
  and succeeds; one with others raises `RuntimeError`, because the
  timeout cannot change while the WDT runs.
- `enable` raises `ArgumentError` for a timeout shorter than about
  0.5 ms. The counter is specified from 0xF ticks of the 32.768 kHz
  clock upward, and anything below that resets the board faster than it
  can reach a prompt.
- `start_tick` has nothing to configure: the counter is wired to the
  32.768 kHz LFCLK with no prescaler.
- `get_count` returns 0. The hardware exposes the reload value but never
  the live counter, so there is no remaining time to report.
- `caused_reboot?` and `enable_caused_reboot?` give the same answer. A
  forced reboot goes through a system reset request, so the watchdog
  reset reason can only mean a timeout.
