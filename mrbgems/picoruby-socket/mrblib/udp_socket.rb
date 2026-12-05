class UDPSocket
  # UDPSocket is already defined in C (under BasicSocket, itself under IO
  # where mruby-io is in the build; the IO build's methods are at the end)
  # This file adds convenience methods

  if Object.const_defined?(:SocketDNSResolver)
    def bind(host, port)
      if host && host != "" && host != "0.0.0.0"
        host = SocketDNSResolver.resolve_host(host)
      end
      __bind_resolved(host, port)
    end

    def connect(host, port)
      host = SocketDNSResolver.resolve_host(host)
      __connect_resolved(host, port)
    end

    def send(data, flags = 0, host = nil, port = nil)
      host = SocketDNSResolver.resolve_host(host) if host
      host ? __send_resolved(data, flags, host, port) : __send_resolved(data, flags)
    end
  end

  # Receive data with blocking behavior.
  # Ctrl-C closes the socket and raises Interrupt; a close from another
  # task raises IOError.
  def recvfrom(maxlen, flags = 0)
    result = __wait_interruptible { recvfrom_nonblock(maxlen, flags) }
    # @type var result: [String, Array[String | Integer]]
    result
  end

  # Read data from any source (simplified version of recvfrom)
  # Incompatible with CRuby but maxlen should be specified in restricted environments
  def read(maxlen)
    data, _addr = recvfrom(maxlen)
    data
  end

  # Check if socket is at end of file (UDP doesn't have EOF concept)
  def eof?
    closed?
  end

  def gets(separator = "\n")
    raise NotImplementedError, "UDPSocket does not support gets method"
  end

  def readpartial(maxlen)
    raise NotImplementedError, "UDPSocket does not support readpartial method"
  end

  def read_nonblock(maxlen)
    raise NotImplementedError, "UDPSocket does not support read_nonblock method"
  end
end

if Object.const_defined?(:IO) && BasicSocket.ancestors.include?(IO)
  class UDPSocket
    # A UDP socket, the descriptor as the stream of this IO
    def initialize(address_family = Socket::AF_INET)
      fd = UDPSocket.__socket
      super(fd, "r+")
    end

    def bind(host, port)
      UDPSocket.__bind(fileno, host, port)
      nil
    end

    def connect(host, port)
      UDPSocket.__connect(fileno, host, port)
      @remote_host = host
      @remote_port = port
      nil
    end

    # To host and port when given, else to the connected destination
    def send(data, flags = 0, host = nil, port = nil)
      if host && port.nil?
        raise ArgumentError, "wrong number of arguments (given 3, expected 2 or 4)"
      end
      UDPSocket.__send(fileno, data, flags, host, port || 0)
    end

    # [data, ["AF_INET", port, host, host]], or nil with no datagram waiting
    def recvfrom_nonblock(maxlen, flags = 0)
      UDPSocket.__recvfrom(fileno, maxlen, flags)
    end
  end
end
