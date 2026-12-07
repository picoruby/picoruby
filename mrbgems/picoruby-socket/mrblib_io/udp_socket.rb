class UDPSocket
  # A UDP socket, the descriptor as the stream of this IO
  def initialize(address_family = Socket::AF_INET)
    fd = UDPSocket.__socket
    super(fd, "r+")
  end

  private def __addrinfo(host, port)
    Addrinfo.udp(host, port)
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
