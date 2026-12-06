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
