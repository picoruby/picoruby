# picoruby-openthread

Thread (IEEE 802.15.4) networking for PicoRuby, on the OpenThread stack.
nRF52840 is the only platform so far.

## Usage

```ruby
require 'openthread'

OpenThread.init
OpenThread.configure(network_key: "\x00\x11\x22\x33\x44\x55\x66\x77\x88\x99\xaa\xbb\xcc\xdd\xee\xff",
                     pan_id: 0x1234, channel: 15)
OpenThread.start
OpenThread.wait_attached(timeout_ms: 30_000)  # raises OpenThread::ConnectTimeout

puts OpenThread.role        # => :child, :router or :leader
puts OpenThread.eid         # mesh-local EID

sock = OpenThread::UDP.new
sock.bind(5683)
sock.send("hello", 0, "fdde:ad00:beef:0:1234:5678:9abc:def0", 5683)
data, addr = sock.recvfrom(512)  # addr: ["AF_INET6", port, host, host]
sock.close
```

- `configure` needs a 16-byte `network_key`. `pan_id` and `channel` are
  optional, but a node that has them attaches without scanning every
  channel.
- `configure(tlvs: bytes)` installs an Active Dataset made elsewhere. Pass
  raw TLV bytes: `ot-ctl dataset active -x` prints hex text, which has to
  be decoded first.
- `role` is one of `:disabled`, `:detached`, `:child`, `:router` and
  `:leader`. `attached?` is true for the last three.

## Network::Thread

On nRF52, `require 'network'` defines `Network::Thread` as `OpenThread`.
It stands beside `Network::WiFi`, not in its place, because a Thread mesh
has no SSID, DHCP or IPv4. The `ifconfig` shell command shows the role and
the addresses of the Thread link.

## UDP

`OpenThread::UDP` has the methods of `UDPSocket`: `bind`, `send`,
`recvfrom`, `recvfrom_nonblock`, `read` and `close`. It is not named
`UDPSocket`, so it does not collide with picoruby-socket.

- Hosts are IPv6 literals. There is no IPv4 and no DNS.
- `recvfrom` blocks the task, not the CPU.
- A datagram larger than `maxlen` raises and stays queued, so it can be
  read again with a larger buffer.
- `dropped` counts datagrams lost because the receive queue was full or
  the datagram was larger than `OT_UDP_RX_MAX`.

These limits can be raised from the build config:

| Define | Default | Meaning |
|---|---|---|
| `OT_UDP_MAX_SOCKETS` | 2 | Sockets open at once |
| `OT_UDP_RX_SLOTS` | 2 | Datagrams queued per socket |
| `OT_UDP_RX_MAX` | 512 | Largest datagram received |

## Building

The gem does not build OpenThread. The product builds it and compiles
`ports/nrf52/openthread.c` with the OpenThread include paths; the files in
`src/` need none. R2P2-nRF does this with `make NRF52_THREAD=1`.

The nRF52 port runs on mruby/c. The product must build with
`MRBC_TASK_SCHEDULER_HOOK`, whose hook drives OpenThread's tasklets, and
call `OT_process()` wherever it waits without running the scheduler.

When the build includes picoruby-random, its random bytes come from
OpenThread's entropy pool while OpenThread runs, because the two cannot
share the RNG.
