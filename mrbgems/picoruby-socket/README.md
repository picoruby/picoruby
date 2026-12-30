# picoruby-socket

CRuby-compatible Socket implementation for PicoRuby.

## Overview

`picoruby-socket` provides standard Ruby socket classes for PicoRuby, enabling network communication with an API compatible with CRuby's socket library.

## Features

- ✅ **CRuby-compatible API**: Use familiar Ruby socket methods
- ✅ **TCPSocket**: TCP client connections
- ✅ **UDPSocket**: UDP communication with send/receive/bind
- ✅ **TCPServer**: TCP server with accept and backlog support
- ✅ **SSLSocket**: Secure TLS/SSL connections
- ✅ **Certificate Verification**: VERIFY_PEER support on all platforms
- ✅ **IO objects**: on POSIX (mruby) the sockets are IO subclasses, so `IO.select`, `fileno`, `to_io` and the rest of IO work on them; elsewhere they are IO-like
- ✅ **UNIX domain sockets**: `UNIXSocket` and `UNIXServer` on POSIX (mruby), IO objects like the TCP ones
- ✅ **POSIX support**: Native sockets on Linux/macOS/Unix with OpenSSL
- ✅ **RP2040 support**: LwIP stack with MbedTLS for microcontrollers
- ✅ **ROM Certificates**: Efficient certificate loading from flash memory
- ✅ **Dual VM support**: Works with both mruby and mruby/c

## Installation

Add to your `build_config.rb`:

```ruby
conf.gem :core => 'picoruby-socket'
```

## Usage

### Basic TCP Connection

```ruby
require 'socket'

# Connect to a server
socket = TCPSocket.new('example.com', 80)

# Send data
socket.write("GET / HTTP/1.1\r\nHost: example.com\r\n\r\n")

# Read response
response = socket.read(1024)
puts response

# Close connection
socket.close
```

### IO-Compatible Methods

```ruby
socket = TCPSocket.new('example.com', 80)

# Use IO-like methods
socket.puts("GET / HTTP/1.1")
socket.puts("Host: example.com")
socket.puts("")

line = socket.gets
puts line

socket.close
```

### Check Connection Status

```ruby
socket = TCPSocket.new('example.com', 80)

puts socket.remote_host  # => "example.com"
puts socket.remote_port  # => 80
puts socket.closed?      # => false

socket.close
puts socket.closed?      # => true
```

### SSL/TLS Connections with Certificate Verification

#### On POSIX Platforms (Linux/macOS)

Use file paths to CA certificates:

```ruby
require 'socket'

# Create SSL context
ctx = SSLContext.new
ctx.ca_file = "/etc/ssl/certs/ca-certificates.crt"  # Path to CA bundle
ctx.verify_mode = SSLContext::VERIFY_PEER            # Enable verification (default)

# Connect to HTTPS server (using SSLSocket.open for direct connection)
ssl = SSLSocket.open('example.com', 443, ctx)

# Use SSL socket like regular socket
ssl.write("GET / HTTP/1.1\r\nHost: example.com\r\n\r\n")
response = ssl.read(1024)

ssl.close
```

You can also wrap an existing TCPSocket:

```ruby
tcp = TCPSocket.new('example.com', 443)
ssl = SSLSocket.new(tcp, ctx)
ssl.connect
```

#### On RP2040/Microcontrollers

Use the path of a PEM file on the device:

```ruby
require 'socket'

# Create SSL context
ctx = SSLContext.new
ctx.ca_file = "/etc/ssl/ca.pem"            # PEM file on the device
ctx.verify_mode = SSLContext::VERIFY_PEER  # Enable verification (default)

# Connect to HTTPS server (direct mode, recommended for RP2040)
ssl = SSLSocket.open('example.com', 443, ctx)

# Use SSL socket
ssl.write("GET / HTTP/1.1\r\nHost: example.com\r\n\r\n")
response = ssl.read(1024)

ssl.close
```

`ca_file=` reads the whole file into RAM. Use a file that contains only the necessary CA certificates.

**Note**: If the firmware contains the PEM data at a known address, use `ctx.set_ca(addr, size)`. The byte after the data must be NUL, because MbedTLS reads `size + 1` bytes.

**Security Warning**: On RP2040 and RP2350, always set a CA certificate. Without a CA certificate, `VERIFY_PEER` does not verify the server certificate, and the connection continues.

**Clock**: On RP2040 and RP2350, the verification compares the validity period of each certificate with the clock. Set the clock before the first connection. The `wifi_connect` command sets it from NTP. A script that connects by another method must use an RTC, the `ntpdate` command, or `Machine.set_hwclock`. Before that, the clock is in 1970, and the connection fails with `certificate verify failed: not yet valid (is the clock set?)`. An expired certificate fails with `certificate verify failed: expired`.

#### Disable Certificate Verification (Not Recommended)

```ruby
ctx = SSLContext.new
ctx.verify_mode = SSLContext::VERIFY_NONE  # Disable verification

# Rest of the code...
```

**Security Warning**: Disabling certificate verification makes your connection vulnerable to man-in-the-middle attacks. Only use `VERIFY_NONE` for testing purposes.

## API Reference

### TCPSocket

#### Class Methods

- `TCPSocket.new(host, port, local_host = nil, local_port = nil)` - Create new TCP connection. The local address and port are for POSIX builds of the mruby VM
- `TCPSocket.open(host, port, ...)` - As `new`. With a block, POSIX builds of the mruby VM yield the socket and close it afterwards
- `TCPSocket.gethostbyname(host)` - Resolve hostname (simplified)

#### Instance Methods

- `write(data)` - Send data, returns bytes sent
- `read(maxlen = nil)` - Read data, returns string or nil on EOF
- `gets(sep = "\n")` - Read line
- `puts(*args)` - Write lines
- `print(*args)` - Write without newline
- `close` - Close connection
- `closed?` - Check if closed
- `remote_host` - Get remote hostname
- `remote_port` - Get remote port
- `peeraddr` - Get peer address info
- `remote_address` - The peer as an `Addrinfo`
- `local_address` - This end as an `Addrinfo` (POSIX; nil on the embedded ports, which do not tell it)
- `addr` - This end's address info (`["AF_INET", port, host, host]`; a placeholder on the embedded ports)
- `send(data, flags = 0)` - Send with flags (flags ignored for now)
- `recv(maxlen, flags = 0)` - Receive with flags (flags ignored for now)
- `readpartial(maxlen)` - What is there, up to maxlen, waiting for the first byte
- `read_nonblock(maxlen, buf = nil, exception: true)` - What is there without waiting; nil when nothing is pending, `:wait_readable` with `exception: false`
- `ready?` - Bytes are waiting to be read
- `shutdown(how = Socket::SHUT_RDWR)` - End one or both directions (POSIX)
- `setsockopt(level, optname, optval)`, `setsockopt(option)` - Set a socket option (POSIX builds of the mruby VM). `level` and `optname` are an Integer or a name, such as `:TCP, :NODELAY` or `Socket::IPPROTO_TCP, Socket::TCP_NODELAY`. `optval` is an Integer, `true`, `false`, or a String of the bytes of the value
- `getsockopt(level, optname)` - The option as a `Socket::Option`, with `int`, `bool`, `data` and `unpack` (the same builds)
- `do_not_reverse_lookup=` - Taken and kept; `peeraddr` never looks a name up
- `BasicSocket.do_not_reverse_lookup`, `BasicSocket.do_not_reverse_lookup=` - Whether `Socket.getaddrinfo` leaves the names of addresses alone when `reverse_lookup` is nil; true at first (POSIX builds of the mruby VM)
- `fileno`, `to_io`, `wait_readable(timeout = nil)`, `wait_writable(timeout = nil)`, `sync=`, `autoclose=` - IO's, on POSIX

### TCPServer

- `TCPServer.new(host, service, backlog = 5)` - Listen; `host` nil or "" is every interface
- `TCPServer.for_fd(fd)` - A server on a listening descriptor (POSIX; IO's)
- `accept` - The next connection, waiting for it; Ctrl-C raises Interrupt, a close from another task IOError
- `accept_nonblock(exception: true)` - The next connection or, with none pending, nil; `:wait_readable` with `exception: false`
- `accept_loop { |client| }` - `accept` forever

### UNIXSocket

A UNIX domain socket, on POSIX builds of the mruby VM (the host build, where mruby-io is in): an IO object like TCPSocket. Absent on the lwIP ports, which have no such socket.

- `UNIXSocket.new(path)`, `UNIXSocket.open(path) { |sock| ... }` - Connect to the server listening at `path`; `Errno::ENOENT` when none does. `open` is `IO.open`'s: with a block it yields the socket and closes it afterwards
- `UNIXSocket.pair(type = Socket::SOCK_STREAM, protocol = 0)`, `UNIXSocket.socketpair` - Two connected sockets, as `socketpair(2)` makes them
- `path` - This end's bound path, `""` for a connected client
- `addr` - `["AF_UNIX", path]`
- `peeraddr` - `["AF_UNIX", peer_path]`; `""` for a peer with no path
- `local_address`, `remote_address` - The two ends as `Addrinfo` (`unix?`, `unix_path`)
- `remote_host`, `remote_port` - nil: no IP at either end
- `read`, `write`, `gets`, `close`, `fileno`, `IO.select`, `wait_readable` and the rest - IO's, waiting on the task as the TCP sockets do

A path longer than the platform's `sun_path` raises `ArgumentError`, as in CRuby.

### UNIXServer

Subclass of UNIXSocket; the same build.

- `UNIXServer.new(path, backlog = 5)`, `UNIXServer.open(path, backlog = 5) { |server| ... }` - Listen at `path`; `Errno::EADDRINUSE` when a file is there already
- `accept` - The next connection as a UNIXSocket, waiting for it; Ctrl-C raises Interrupt, a close from another task IOError
- `accept_nonblock(exception: true)` - The next connection or, with none pending, nil; `:wait_readable` with `exception: false`
- `accept_loop { |client| }` - `accept` forever
- `path`, `addr` - The listening path

Closing the server leaves the file at `path`, as CRuby does; whoever made it unlinks it.

### BasicSocket

Base class of the socket types. On POSIX builds of the mruby VM (the host, where mruby-io is in the build) it is a subclass of `IO`, and a socket is an IO stream over its descriptor: `close`, `fileno`, `IO.select` and the rest are IO's, and the reads and writes wait on their task (see below). On the lwIP ports (RP2040, ESP32) and on mruby/c it is a subclass of `Object`, with the IO-like methods written in Ruby (`BasicSocket::IOCompat`).

Where mruby-io lacks a method of CRuby's IO (`readpartial`, `read_nonblock`, `write_nonblock`, `to_io`, `nonblock?`, `nonblock=`, `nonblock`, `IO::WaitReadable`), the gem defines it on `IO`, each only when IO has none; they go once mruby-io has them.

The gem always replaces `wait_readable` and `wait_writable` of `IO`. When another task closes the stream during the wait, these methods return `self`. The methods of mruby-io raise `IOError` in that case.

These methods are what CRuby's `io/wait` and `io/nonblock` add to IO. So `require "io/wait"` and `require "io/nonblock"` succeed in this build and load nothing more. The reads and writes of a socket wait on their task whether or not `nonblock=` set the flag.

On POSIX, a read or a write that must wait holds only the task that calls it. IO's own methods wait in `read(2)` and `write(2)`, and that wait holds every task. So `BasicSocket` gives its own versions of these methods:

- Reads: `gets`, `read`, `readpartial`, `readline`, `readlines`, `getc`, `getbyte`, `readchar`, `readbyte`, `eof?`
- Writes: `write`, `<<`, `print`, `puts`, `putc`

A read fills the read buffer of IO without a wait until IO's method can finish from the buffer. Between two fills, the read calls `wait_readable`. A write sends `write_nonblock` pieces and calls `wait_writable` between them. Thus a peer that stops halfway through a line, or that reads nothing, holds only its own task.

In a task, `wait_readable` and `wait_writable` park the task on a `Task::Queue`. A scheduler service polls the descriptors of all parked tasks with one `poll(2)` call. The service runs at each task switch and at each idle tick. It wakes each task whose descriptor is ready. `accept` and `recvfrom` wait in the same way.

The gem also replaces `IO.select` for every IO, not only for sockets. mruby-io's `IO.select` waits in `select(2)`, and that wait holds every task. The replacement keeps a timeout of 0 as mruby-io's. With any other timeout, it parks the task on the descriptors in the same way, and then asks mruby-io's `IO.select` with a timeout of 0. It checks again at least every 100 ms, for a descriptor that the table cannot watch.

### Socket

Subclass of BasicSocket that holds the constants, as in CRuby. Each is also in `Socket::Constants`.

- `Socket::AF_UNSPEC`, `Socket::AF_INET`, `Socket::AF_INET6` - Address families (`PF_*` aliases too)
- `Socket::AF_UNIX`, `Socket::PF_UNIX` - The UNIX family, on POSIX
- `Socket::SOCK_STREAM`, `Socket::SOCK_DGRAM`, `Socket::SOCK_RAW` - Socket types
- `Socket::IPPROTO_IP`, `Socket::IPPROTO_TCP`, `Socket::IPPROTO_UDP` - Protocols
- `Socket::SHUT_RD`, `Socket::SHUT_WR`, `Socket::SHUT_RDWR` - `shutdown` directions
- `Socket::SOL_SOCKET`, `Socket::SO_*`, `Socket::TCP_NODELAY`, `Socket::TCP_KEEP*`, `Socket::IP_*` - Levels and options of `setsockopt`, as far as the platform has them (POSIX builds of the mruby VM)
- `Socket::AI_PASSIVE`, `Socket::AI_CANONNAME`, `Socket::AI_NUMERICHOST`, `Socket::AI_NUMERICSERV` - Flags of `getaddrinfo` (POSIX builds of the mruby VM)

The values are the platform's on POSIX and lwIP's elsewhere.

- `Socket.tcp_server_sockets(host, port) { |sockets| }` - Listening sockets for the address (one, IPv4), closed after the block (POSIX)
- `Socket.gethostname` - The host's name (POSIX)
- `Socket.getaddrinfo(host, service, family = nil, socktype = nil, protocol = nil, flags = nil, reverse_lookup = nil)` - The addresses of a host, each as `["AF_INET", port, host, address, family, socktype, protocol]` (POSIX builds of the mruby VM). The other tasks wait while it looks a name up

### SSLContext

#### Class Methods

- `SSLContext.new()` - Create new SSL context

#### Constants

- `SSLContext::VERIFY_NONE` - Disable certificate verification
- `SSLContext::VERIFY_PEER` - Enable certificate verification (default)

#### Instance Methods

- `ca_file=(path)` - Set CA certificate from a PEM file (all platforms; the embedded ports read the file into RAM)
- `set_ca(addr, size)` - Set CA certificate from a memory address (RP2040 and ESP32)
- `verify_mode=(mode)` - Set verification mode (VERIFY_NONE or VERIFY_PEER)
- `verify_mode` - Get current verification mode

### SSLSocket

#### Class Methods

- `SSLSocket.new(tcp_socket, ssl_context)` - Create SSL socket from existing TCP connection
- `SSLSocket.open(hostname, port, ssl_context)` - Create and connect SSL socket directly (recommended for RP2040)

#### Instance Methods

- `connect` - Perform SSL/TLS handshake
- `write(data)` - Send encrypted data
- `read(maxlen = nil)` - Read encrypted data
- `close` - Close SSL connection
- `closed?` - Check if closed
- `remote_host` - Get remote hostname
- `remote_port` - Get remote port

The IO-like methods (`gets`, `puts`, `print`, `read`, `write`, `eof?`, `peeraddr`) come from `BasicSocket::IOCompat`. An SSLSocket is not an `IO` (as OpenSSL's is not in CRuby): where the sockets are IO objects it is a subclass of `Object`, elsewhere of `BasicSocket`.

## Implementation Status

### Phase 1 ✅ Completed
- TCPSocket with POSIX implementation
- Basic read/write/close operations
- IO-compatible methods
- Dual VM bindings (mruby and mruby/c)

### Phase 2 ✅ Completed
- UDPSocket implementation
- UDP send/receive/sendto operations
- Bind functionality

### Phase 3 ✅ Completed
- TCPServer implementation
- Accept connections
- Server backlog support

### Phase 4 ✅ Completed
- Net::HTTP implementation (separate gem: picoruby-net-http)
- GET, POST, PUT, DELETE support
- Regex-free implementation for VM compatibility

### Phase 5 ✅ Completed
- SSLSocket with OpenSSL (POSIX) and MbedTLS (RP2040)
- HTTPS support via Net::HTTP
- Certificate verification with VERIFY_PEER
- SNI (Server Name Indication) support
- ROM-based certificates for microcontrollers

### Phase 6 ✅ Completed
- LwIP implementation for RP2040
- Raspberry Pi Pico support
- Callback-based async architecture
- Platform abstraction layer

## Platform Support

### POSIX Platforms
- ✅ Linux
- ✅ macOS
- ✅ Unix-like systems
- Uses native POSIX sockets
- OpenSSL for SSL/TLS
- File-based CA certificates

### Embedded Platforms
- ✅ Raspberry Pi Pico (RP2040/RP2350)
- Uses LwIP TCP/IP stack
- MbedTLS for SSL/TLS
- CA certificates from a PEM file (`ca_file=`) or a memory address (`set_ca`)
- Supports both mruby and mruby/c VMs

## Architecture

```
┌─────────────────────────────────────┐
│      Ruby Application Code          │
└─────────────────────────────────────┘
              ↓
┌─────────────────────────────────────┐
│   Ruby API (mrblib/)                │
│   - TCPSocket                       │
│   - BasicSocket                     │
└─────────────────────────────────────┘
              ↓
┌─────────────────────────────────────┐
│   mruby VM Bindings (src/mruby/)    │
│   POSIX: BasicSocket < IO, the      │
│   stream is mruby-io's; the gem's   │
│   C hands descriptors over          │
│   (socket_io.c)                     │
└─────────────────────────────────────┘
              ↓
┌─────────────────────────────────────┐
│   C Implementation (ports/posix/)   │
│   - socket()                        │
│   - connect()                       │
│   - send() / recv()                 │
└─────────────────────────────────────┘
              ↓
┌─────────────────────────────────────┐
│   OS Network Stack                  │
│   (Linux/macOS kernel)              │
└─────────────────────────────────────┘
```

## Examples

See the [test](test/) directory for more examples.

## Testing

Tests are located in `test/tcp_socket_test.rb`. Some tests require network connectivity and are commented out by default.

To run tests:

```bash
rake test
```

## Compatibility with CRuby

This implementation aims for compatibility with CRuby's socket library, but with some limitations:

- ✅ Most common TCPSocket methods
- ✅ IO-compatible methods (read, write, gets, puts)
- ✅ `is_a?(IO)` on POSIX builds of the mruby VM; false on the lwIP ports and on mruby/c (duck typing there)
- ⚠️ A bare `accept_nonblock` or `read_nonblock` answers nil when nothing is pending (CRuby raises `IO::EAGAINWaitReadable`); `exception: false` answers `:wait_readable` as CRuby does
- ⚠️ `Addrinfo` covers IP addresses only, as `remote_address`, `local_address`, `Addrinfo.tcp` and `Addrinfo.udp` give them: `Addrinfo.tcp` and `Addrinfo.udp` keep the host as given (no name resolution), and there is no packed sockaddr. Where sockets are IO objects, `remote_address` and `local_address` give the IP address the socket reports; on the embedded ports `remote_address` gives the host as given to connect, and `local_address` is nil
- ⚠️ A read, a write or an `IO.select` that must wait holds only its task (see BasicSocket), with these limits:
  - Outside a task (the top level of a script), the wait checks the descriptors again every 10 ms.
  - Inside a block that C calls (`each` of a C method, for example), the wait holds the other tasks too.
- ⚠️ Some socket options not supported
- ❌ Unix domain sockets not supported
- ❌ Raw sockets not supported

## Contributing

Contributions are welcome! Please see the main PicoRuby repository for contribution guidelines.

## License

MIT License - see LICENSE file for details

## Related Gems

- `picoruby-net-http` - Net::HTTP implementation (Phase 4)
- `picoruby-mbedtls` - TLS/SSL support (Phase 5)
