# UNIX domain sockets as IO objects (the host build): the stream is IO's,
# made from the descriptor UNIXSocket.__connect, UNIXServer.__listen and
# UNIXServer.__accept hand over (socket_io.c), as TCPSocket and TCPServer
# are made. They are absent on the lwIP ports, which have no such socket.
class UNIXSocket
  # Connect to the listener at path. fd, when given, is a descriptor to
  # take as this socket's stream instead; UNIXServer passes its listening
  # one.
  def initialize(path, fd = nil)
    fd = UNIXSocket.__connect(path) if fd.nil?
    super(fd, "r+")
    self.sync = true
  end

  # UNIXSocket.open and UNIXServer.open are IO.open's: new with the same
  # arguments, and with a block the socket yielded then closed

  # Two connected sockets, as socketpair(2) makes them
  def self.pair(type = Socket::SOCK_STREAM, protocol = 0)
    fds = UNIXSocket.__socketpair(type)
    a = UNIXSocket.for_fd(fds[0], "r+")
    b = UNIXSocket.for_fd(fds[1], "r+")
    a.sync = true
    b.sync = true
    [a, b]
  end

  class << self
    alias socketpair pair
  end

  # This end's bound path; "" when it has none (a connected client)
  def path
    BasicSocket.__unix_sockname(fileno)
  end

  def addr
    ["AF_UNIX", path]
  end

  # The peer's path; "" for a peer with none
  def peeraddr
    ["AF_UNIX", BasicSocket.__unix_peername(fileno)]
  end

  def local_address
    Addrinfo.unix(path)
  end

  def remote_address
    Addrinfo.unix(BasicSocket.__unix_peername(fileno))
  end

  # Neither end has an IP address
  def remote_host
    nil
  end

  def remote_port
    nil
  end
end
