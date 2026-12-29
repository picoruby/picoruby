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
