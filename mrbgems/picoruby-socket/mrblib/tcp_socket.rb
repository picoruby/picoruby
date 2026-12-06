class TCPSocket
  # TCPSocket is mostly implemented in C (its superclass is set there:
  # BasicSocket, itself under IO where mruby-io is in the build)
  # This file provides additional Ruby-level methods

  if Object.const_defined?(:SocketDNSResolver)
    def initialize(host, port)
      host = SocketDNSResolver.resolve_host(host)
      __initialize_poll(host, port)
      event_queue = @event_queue
      return unless event_queue

      while __connection_state == 1
        __wait_for_event(event_queue, "connection timed out")
      end
      return if __connection_state == 2

      message = __error_message
      close
      raise SocketError, message || "failed to connect"
    end
  end

  # Class methods

  def self.open(host, port)
    new(host, port)
  end

  def self.gethostbyname(host)
    # Simplified version - returns the host as-is
    # In a full implementation, this would do actual DNS resolution
    [host, [], 2, host]
  end

  # Instance methods

  unless Object.const_defined?(:IO) && BasicSocket.ancestors.include?(IO)
    def addr
      # Returns [address_family, port, hostname, numeric_address]
      # For local address (not yet implemented, returns placeholder; the IO
      # build asks the socket, BasicSocket#addr)
      ["AF_INET", 0, "0.0.0.0", "0.0.0.0"]
    end
  end

  def connected?
    !closed?
  end

  if Object.const_defined?(:SocketDNSResolver)
    def readpartial(maxlen, outbuf = nil)
      data = __readpartial_event_queue(maxlen, "read timeout")
      outbuf ? outbuf.replace(data) : data
    end
  end
end

if Object.const_defined?(:IO) && BasicSocket.ancestors.include?(IO)
  class TCPSocket
    # Connect, then take the descriptor as the stream of this IO
    def initialize(host, port)
      fd = TCPSocket.__connect(host, port)
      super(fd, "r+")
      self.sync = true
      @remote_host = host
      @remote_port = port
    end

    # The peer of a socket made from a descriptor (TCPServer#accept_nonblock)
    private def __set_peer(host, port)
      @remote_host = host
      @remote_port = port
    end
  end
end
