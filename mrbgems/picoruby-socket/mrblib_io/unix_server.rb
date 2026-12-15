class UNIXServer
  # Listen at path, then take the descriptor as this IO's stream. The file
  # stays when the server closes, as in CRuby; its owner unlinks it.
  def initialize(path, backlog = 5)
    super(path, UNIXServer.__listen(path, backlog))
  end

  # The next pending connection as a UNIXSocket. With none: nil for the
  # bare call (the gem's contract, what accept polls on), :wait_readable
  # with exception: false, as CRuby answers.
  def accept_nonblock(exception: true)
    fd = UNIXServer.__accept(fileno)
    if fd.nil?
      return exception ? nil : :wait_readable
    end
    sock = UNIXSocket.for_fd(fd, "r+")
    sock.sync = true
    sock
  end

  # As TCPServer#accept (mrblib/tcp_server.rb): the next connection,
  # waiting for it over BasicSocket's interruptible wait; Ctrl-C raises
  # Interrupt, a close from another task IOError
  def accept
    client = __wait_interruptible { accept_nonblock }
    # @type var client: UNIXSocket
    client
  end

  # As TCPServer#accept_loop: accept forever, yielding each client; the
  # INT handler stays installed for the whole loop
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
end
