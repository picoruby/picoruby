# TCPServer class - CRuby compatible TCP server implementation
#
# Usage:
#   # CRuby compatible
#   server = TCPServer.new(nil, 8080)
#   server = TCPServer.new("127.0.0.1", 8080)
#
#   # PicoRuby extension with backlog
#   server = TCPServer.new(nil, 8080, 10)
#   server = TCPServer.new("127.0.0.1", 8080, 15)
#
#   loop do
#     client = server.accept
#     # handle client...
#     client.close
#   end
#   server.close

class TCPServer
  # Create a new TCP server listening on the specified port
  #
  # CRuby compatible signature with optional backlog extension:
  #   new(host, service)           - Listen on the specified host and port
  #   new(host, service, backlog)  - Full parameters with backlog
  #
  # @param host [String, nil] Hostname or IPv4 address to listen on; nil or "" is every
  #   interface (POSIX only: the embedded ports listen on every interface)
  # @param service [Integer] Port number to listen on (1-65535)
  # @param backlog [Integer] Maximum number of pending connections (default: 5)
  # @raise [ArgumentError] if port is invalid or wrong number of arguments
  # @raise [TypeError] if arguments have wrong types
  # @raise [RuntimeError] if server creation fails
  # (Implementation is in C bindings)

  # Accept an incoming client connection (blocking, interruptible)
  #
  # This method blocks until a client connects to the server.
  # Ctrl-C closes the server and raises Interrupt here; a close from
  # another task raises IOError instead.
  #
  # @return [TCPSocket] Connected client socket
  # @raise [Interrupt] if interrupted by Ctrl-C
  # @raise [IOError] if the server was closed by another task
  def accept
    client = __wait_interruptible { accept_nonblock }
    # @type var client: TCPSocket
    client
  end

  # Accept an incoming client connection (non-blocking)
  #
  # This method returns immediately. If a client is waiting, returns the client socket.
  # Otherwise returns nil.
  #
  # @return [TCPSocket, nil] Connected client socket or nil if no connection available
  # @raise [RuntimeError] if accept fails
  # (Implementation is in C bindings)

  # Accept connections in a loop, yielding each client to the block
  #
  # This is a convenience method for the common pattern of accepting
  # connections in an infinite loop.
  #
  # The INT handler is kept installed for the whole loop, so Ctrl-C while
  # the block is still handling a client closes the listening socket too.
  #
  # @yield [client] Passes each accepted client to the block
  # @yieldparam client [TCPSocket] Connected client socket
  # @return [void] Never returns (infinite loop)
  # @raise [Interrupt] if interrupted by Ctrl-C
  # @raise [IOError] if the server was closed by another task
  #
  # Example:
  #   server.accept_loop do |client|
  #     puts "Client connected"
  #     client.write("Hello!\n")
  #     client.close
  #   end
  def accept_loop
    owner = __install_int_handler
    begin
      while true
        client = accept
        yield client
      end
    ensure
      __restore_int_handler if owner
    end
  end

  # Close the server socket
  #
  # After calling this method, the server will no longer accept
  # new connections. Any existing client connections remain open.
  #
  # @return [nil]
  # (Implementation is in C bindings)
end

if Object.const_defined?(:IO) && BasicSocket.ancestors.include?(IO)
  class TCPServer
    # Listen, then take the descriptor as the stream of this IO
    def initialize(host, service, backlog = 5)
      fd = TCPServer.__listen(host, service, backlog)
      super(fd, "r+")
    end

    # The next pending connection as a TCPSocket. With none: nil for the
    # bare call (the gem's contract, what accept polls on), :wait_readable
    # with exception: false, as CRuby answers.
    def accept_nonblock(exception: true)
      accepted = TCPServer.__accept(fileno)
      if accepted.nil?
        return exception ? nil : :wait_readable
      end
      sock = TCPSocket.for_fd(accepted[0], "r+")
      sock.sync = true
      sock.__send__(:__set_peer, accepted[1], accepted[2])
      sock
    end
  end
end
