# picoruby-openssl-ssl

`OpenSSL::SSL` of CRuby, for clients, over the OpenSSL library of the host.
For the mruby VM on POSIX. picoruby-openssl has the rest of `OpenSSL`, and
`require 'openssl'` is enough for both, except in a build that sets
`lazy_init` on this gem: there it is loaded by `require 'openssl/ssl'`.

```ruby
require 'socket'
require 'openssl'

context = OpenSSL::SSL::SSLContext.new
context.set_params # verify the certificate and its hostname

socket = OpenSSL::SSL::SSLSocket.new(TCPSocket.new("example.com", 443), context)
socket.sync_close = true
socket.hostname = "example.com"
socket.connect
socket.write "GET / HTTP/1.0\r\nHost: example.com\r\n\r\n"
puts socket.read
socket.close
```

As in CRuby, a new context verifies nothing. `set_params` turns on both
checks, with the certificate authorities of the host. To set them one by
one, `verify_mode` and `ca_file` or `ca_path` are for the certificate, and
`verify_hostname` for its name: the certificate is then checked against
the name given to `hostname=` before `connect`.

An `SSLSocket` encrypts the connection it is given, so it works through a
proxy and after STARTTLS. `SSLSocket` of picoruby-socket opens a connection
of its own instead. A read or a write that has to wait holds only the task
that calls it.

## Adding it to a build

```ruby
conf.gem core: "picoruby-openssl-ssl"
```

It links `ssl` and `crypto`, as picoruby-socket does on POSIX. It is a gem
of its own so that a build with picoruby-openssl alone needs neither the
library nor sockets. A build that is not for POSIX stops with an error.

## API

- `OpenSSL::SSL::SSLContext`: `set_params`, `setup`, `verify_mode`,
  `verify_hostname`, `verify_depth`, `ca_file`, `ca_path`, `min_version=`,
  `max_version=`, `ssl_version=`, `ciphers=`, `ciphersuites=`,
  `alpn_protocols`, `options`, `session_cache_mode`
- `OpenSSL::SSL::SSLSocket`: `open`, `new(io, context)`, `hostname`,
  `connect`, `connect_nonblock`, `post_connection_check`, `sysread`,
  `syswrite`, `sysclose`, `sync_close`, `io` (`to_io`), `context`,
  `pending`, `ssl_version`, `cipher`, `state`, `verify_result`,
  `alpn_protocol`, `session_reused?`, and from `OpenSSL::Buffering` `read`,
  `readpartial`, `read_nonblock`, `gets`, `readline`, `readlines`, `each`,
  `getc`, `getbyte`, `eof?`, `write`, `write_nonblock`, `<<`, `print`,
  `puts`, `printf`, `flush`, `close` and the like
- The errors `SSLError`, `SSLErrorWaitReadable` and `SSLErrorWaitWritable`,
  and the constants `VERIFY_*`, `TLS1_2_VERSION` and the other versions,
  and the common `OP_*`

## Differences from CRuby

- There is no server side: no `SSLServer`, `accept` or certificate of
  one's own.
- There is no `OpenSSL::X509` or `OpenSSL::PKey`, so `peer_cert` is not
  there, and `cert=`, `key=`, `cert_store=`, `extra_chain_cert=` and
  `verify_callback=` raise `NotImplementedError` for anything but nil. Name
  the authorities with `ca_file` or `ca_path`.
- Sessions are not reused: there is no `session` or `session=`.
- What is written is sent at once. `sync` is always true.
- `gets` takes a String as the separator, not a Regexp, and not an empty one.
- When two tasks write to one socket, the second waits for the first. As in
  CRuby, this is not so for `write_nonblock`: once it asked to wait, the
  next write has to be the same String again.
- For an IP address as `hostname=`, no name is asked for (SNI has only names).
