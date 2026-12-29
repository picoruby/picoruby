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
