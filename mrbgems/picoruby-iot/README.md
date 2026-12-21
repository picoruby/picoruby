# picoruby-iot

The parts of a device that records data and sends messages over a network.
The device can run for months without a person near it.

The gem gives these parts:

- A main loop that continues after an error, and a watchdog that resets the device when a task stops.
- A link to the network that connects again after a loss.
- A clock that the network sets.
- An outbox that keeps the messages over a power failure and sends each message until the receiver accepts it.
- Daily files and the counts of the health of the device.

The application selects a link (WiFi, cellular or BLE) and puts the parts together.

## Version

```ruby
IoT::VERSION  # => 1
```

`IoT::VERSION` is an Integer.
A breaking change of the API increases it by 1.
A change that keeps the API does not change it.
Thus an application can stop when the version is not the one that it knows:

```ruby
raise "picoruby-iot #{IoT::VERSION} is not supported" unless IoT::VERSION == 1
```

## The gems of a link

The gem does not add the gems of a link as dependencies.
Each link needs memory, and a device uses only one link.
Add the gems of your link to your build config.

| Link | Class | Gems to add |
|---|---|---|
| WiFi | `IoT::WiFiLink` | `picoruby-network` (and `picoruby-cyw43` on a Raspberry Pi Pico W) |
| WiFi | `IoT::WiFiLink.load` | Also `picoruby-yaml`, `picoruby-base64` and `picoruby-mbedtls` |
| WiFi | `IoT::NtpTime` | `picoruby-net-ntp` |
| WiFi | `IoT::NetHttpClient` | `picoruby-net-http` |
| Cellular | `IoT::CellularLink`, `IoT::CellularTime`, `IoT::CellularHttpClient` | `picoruby-quectel_cellular` |
| BLE | `IoT::BleLink`, `IoT::GatewayTime`, `IoT::BleTransport` | None yet: these classes are stubs |
| Any | `IoT::Supervisor` | `picoruby-watchdog` |

A missing gem does not stop the build.
The device stops at run time with a `NameError`, such as `uninitialized constant Network`.

`IoT::JsonFile` and `IoT::DailyFiles` use `File` and `Dir` of the platform, such as the file system of R2P2.

## The three parts to change

The application changes the link with three parts:

| Part | Base class | WiFi | Cellular | BLE (stub) |
|---|---|---|---|---|
| The connection | `IoT::Link` | `WiFiLink` | `CellularLink` | `BleLink` |
| The current time | `IoT::TimeSource` | `NtpTime` | `CellularTime` | `GatewayTime` |
| The delivery of a message | `IoT::Transport` | `HttpsTransport` with `NetHttpClient` | `HttpsTransport` with `CellularHttpClient` | `BleTransport` |

The other parts work with all links.

A method of a base class raises `AbstractMethodError` when a subclass does not give the method.
Ruby 4.1 adds this class under `ScriptError` (Feature #18915), and mruby has it too.
`rescue => e` does not catch it, so a program that uses a stub stops at once.

## Example

This example sends a message each hour to a server over WiFi.

```ruby
require "iot"

raise "picoruby-iot #{IoT::VERSION} is not supported" unless IoT::VERSION == 1

class MyTransport < IoT::HttpsTransport
  # Return [host, path, body, headers] for an entry of the outbox
  def request(entry)
    body = JSON.generate({ "text" => entry["text"] })
    # The server uses the key to find a message that it received two times
    ["example.com", "/messages", body, {
      "Content-Type" => "application/json",
      "Idempotency-Key" => entry["key"]
    }]
  end
end

clock = IoT::Clock.new
runner = IoT::Runner.new(clock: clock, supervisor: IoT::Supervisor.new)
health = IoT::Health.new
link = IoT::WiFiLink.load  # /etc/network/wifi.yml of R2P2
keeper = IoT::LinkKeeper.new(link, clock, heartbeat: runner.heartbeat) { health.link_down += 1 }
source = IoT::NtpTime.new
transport = MyTransport.new(IoT::NetHttpClient.new(ca_file: "/home/ca.pem"))
outbox = IoT::Outbox.new(IoT::JsonFile.new("/home/outbox.json"))
next_hour = 0

runner.start
# Set the clock before the first message
until clock.valid? || !runner.running?
  runner.beat
  clock.sync(source) if keeper.keep
  runner.wait
end

runner.run(on_error: Proc.new { health.errors += 1 }) do
  now = clock.now
  if next_hour <= now
    outbox.add({ "text" => "Hello at #{now}" })
    next_hour = now + 3600
  end
  if keeper.keep && (entry = outbox.next_entry(now))
    runner.beat(transport.time_limit + 120)
    result, detail = transport.deliver(entry)
    health.send_errors += 1 if result != :ok
    outbox.finish(entry, result, clock.now)
  end
end
puts "Stopped"
```

## Cellular

The three parts of the cellular link share one module:

```ruby
uart = UART.new(unit: :RP2040_UART1, txd_pin: 8, rxd_pin: 9, baudrate: 115200)
modem = QuectelCellular::HTTPSClient.new(cacert: "UFS:ca.pem", uart: uart)
link = IoT::CellularLink.new(modem, ca_file: "/home/ca.pem", ca_name: "ca.pem")
source = IoT::CellularTime.new(modem)
transport = MyTransport.new(IoT::CellularHttpClient.new(modem))
```

The module does TLS with the root certificates in its own storage.
`CellularLink#connect` uploads `ca_file` there as `ca_name`, if the file is not there.
Give the same name in the `cacert` of the module.

## The results of a delivery

`Transport#deliver` returns `[result, detail]`.
Give `result` to `Outbox#finish`.

| Result | Meaning | The outbox |
|---|---|---|
| `:ok` | The receiver accepted the message | Removes the entry |
| `:retry` | No response, or an error that can go away | Keeps the entry and sends it again after 1, 2, 4, 8 and then 10 minutes |
| `:give_up` | Another request cannot succeed | Removes the entry |

`HttpsTransport#classify` gives `:retry` for 408, 429 and 5xx, `:ok` for 2xx, and `:give_up` for the other codes.
Override it for the rules of your server.

The outbox keeps 20 entries at most.
When a 21st entry comes, the outbox drops the oldest one.

## FemtoRuby

picoruby-iot works on PicoRuby (the mruby VM) only.
FemtoRuby (mruby/c) does not have `AbstractMethodError` yet.
It also cannot spawn a task from a block, which `IoT::Runner#add_task` and `IoT::Supervisor` do.
