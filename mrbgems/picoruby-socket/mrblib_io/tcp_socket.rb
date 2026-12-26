class TCPSocket
  # Connect, then take the descriptor as the stream of this IO. local_host
  # and local_port are this end's address, which the system picks without
  # them.
  def initialize(host, port, local_host = nil, local_port = nil)
    fd = TCPSocket.__connect(host, port, local_host, local_port)
    super(fd, "r+")
    self.sync = true
    @remote_host = host
    @remote_port = port
  end

  # IO.open's: new with the same arguments, and with a block the socket is
  # yielded and closed afterwards
  def self.open(host, port, local_host = nil, local_port = nil) # steep:ignore MethodBodyTypeMismatch
    super
  end

  # The peer of a socket made from a descriptor (TCPServer#accept_nonblock)
  private def __set_peer(host, port)
    @remote_host = host
    @remote_port = port
  end
end
