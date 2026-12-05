# Sockets as IO objects: the host build, where mruby-io is in, has
# BasicSocket < IO; the other builds skip these tests (picotest names the
# class after the file, so the class is defined everywhere and skips in setup).
require 'socket'

class SocketIOTest < Picotest::Test
  def setup
    skip "sockets are not IO on this build" unless Object.const_defined?(:IO) && BasicSocket.ancestors.include?(IO)
  end

  # IO.select's result once io is readable, probing with no timeout: a
  # timed select is cut short by the VM's tick signal and then answers an
  # empty [[], [], []], so a test cannot wait inside one select call.
  def select_readable(io)
    i = 0
    while i < 1000
      r = IO.select([io], nil, nil, 0)
      return r if r && !r[0].empty?
      sleep_ms 1
      i += 1
    end
    nil
  end

  def test_tcp_classes_are_io
    server = TCPServer.new("127.0.0.1", 18100)
    client = TCPSocket.new("127.0.0.1", 18100)
    assert_true server.is_a?(IO)
    assert_true client.is_a?(IO)
    assert_true server.fileno.is_a?(Integer)
    client.close; server.close
  end

  def test_ssl_socket_is_not_io
    assert_false SSLSocket.ancestors.include?(IO)
    assert_true SSLSocket.ancestors.include?(BasicSocket::IOCompat)
  end

  def test_select_sees_a_pending_connection
    server = TCPServer.new("127.0.0.1", 18101)
    idle = IO.select([server], nil, nil, 0)
    assert_true idle.nil? || idle[0].empty?   # nil, or [[], [], []] when the tick cut the select short
    client = TCPSocket.new("127.0.0.1", 18101)
    assert_equal [[server], [], []], select_readable(server)
    client.close; server.close
  end

  def test_accept_nonblock_answers
    server = TCPServer.new("127.0.0.1", 18102)
    assert_nil server.accept_nonblock
    assert_equal :wait_readable, server.accept_nonblock(exception: false)
    client = TCPSocket.new("127.0.0.1", 18102)
    sock = nil
    i = 0
    while sock.nil? && i < 100
      sock = server.accept_nonblock(exception: false)
      sock = nil if sock == :wait_readable
      i += 1
    end
    assert_true sock.is_a?(TCPSocket)
    assert_equal client.addr[1], sock.peeraddr[1]
    assert_equal "127.0.0.1", sock.remote_host
    assert_equal 18102, sock.addr[1]
    assert_equal 18102, client.remote_port
    assert_equal "AF_INET", client.peeraddr[0]
    sock.close; client.close; server.close
  end

  def test_write_read_round_trip
    server = TCPServer.new("127.0.0.1", 18103)
    client = TCPSocket.new("127.0.0.1", 18103)
    sock = server.accept
    assert_equal 5, client.send("hello", 0)
    assert_equal "hello", sock.read(5)
    sock.write("ab\n")
    assert_equal "ab\n", client.gets
    assert_false sock.ready?
    client.write("x")
    sleep_ms 20
    assert_true sock.ready?
    assert_equal "x", sock.readpartial(10)
    sock.close; client.close; server.close
  end

  def test_accept_nonblock_on_closed_server_raises_ioerror
    server = TCPServer.new("127.0.0.1", 18104)
    server.close
    assert_raise(IOError) { server.accept_nonblock }
  end

  def test_failed_listen_leaks_no_descriptor
    taken = TCPServer.new("127.0.0.1", 18105)
    i = 0
    while i < 100
      assert_raise(RuntimeError) { TCPServer.new("127.0.0.1", 18105) }
      i += 1
    end
    free = TCPServer.new("127.0.0.1", 18106)
    assert_false free.closed?
    free.close; taken.close
  end

  def test_udp_is_io_and_round_trips
    server = UDPSocket.new
    server.bind("127.0.0.1", 18110)
    assert_true server.is_a?(IO)
    assert_nil server.recvfrom_nonblock(10)
    client = UDPSocket.new
    assert_raise(ArgumentError) { client.send("hi", 0, "127.0.0.1") }   # a host without a port, as CRuby refuses
    assert_equal 2, client.send("hi", 0, "127.0.0.1", 18110)
    data, addr = server.recvfrom(10)
    assert_equal "hi", data
    assert_equal "127.0.0.1", addr[2]
    client.send("x", 0, "127.0.0.1", 18110)
    assert_equal [[server], [], []], select_readable(server)
    client.close; server.close
  end

  def test_tcp_server_sockets_and_for_fd
    sockets = Socket.tcp_server_sockets("127.0.0.1", 18111)
    assert_equal 1, sockets.size
    assert_true sockets[0].is_a?(Socket)
    assert_equal 18111, sockets[0].addr[1]
    # as WEBrick does: the Socket gives the descriptor up, the TCPServer owns it
    sockets[0].autoclose = false
    server = TCPServer.for_fd(sockets[0].fileno)
    client = TCPSocket.new("127.0.0.1", 18111)
    assert_equal [[server], [], []], select_readable(server)
    client.close; server.close
    closed = nil
    Socket.tcp_server_sockets("127.0.0.1", 18112) { |ss| closed = ss }
    assert_true closed[0].closed?
  end

  def test_for_fd_server_survives_closing_autoclose_false_socket
    s = Socket.tcp_server_sockets("127.0.0.1", 18113)[0]
    s.autoclose = false
    server = TCPServer.for_fd(s.fileno)
    s.close
    client = TCPSocket.new("127.0.0.1", 18113)
    assert_equal [[server], [], []], select_readable(server)
    client.close; server.close
  end

  def test_gethostname
    name = Socket.gethostname
    assert_true name.is_a?(String)
    assert_false name.empty?
  end

  def test_shutdown_and_do_not_reverse_lookup
    server = TCPServer.new("127.0.0.1", 18114)
    client = TCPSocket.new("127.0.0.1", 18114)
    sock = server.accept
    sock.do_not_reverse_lookup = true
    assert_true sock.do_not_reverse_lookup
    assert_equal 0, client.shutdown
    assert_nil sock.gets
    begin
      assert_equal 0, server.shutdown
    rescue Errno::ENOTCONN
      assert_true true   # a listening socket has no connection to shut down, on this platform
    end
    sock.close; client.close; server.close
  end

  def test_mixed_reads_honour_the_buffer
    server = TCPServer.new("127.0.0.1", 18115)
    client = TCPSocket.new("127.0.0.1", 18115)
    sock = server.accept
    client.write("ab\ncd")
    assert_equal "ab\n", sock.gets
    assert_equal "cd", sock.readpartial(10)
    assert_nil sock.read_nonblock(10)
    assert_equal :wait_readable, sock.read_nonblock(10, exception: false)
    sock.close; client.close; server.close
  end

  def test_readpartial_raises_eof_after_peer_closes
    server = TCPServer.new("127.0.0.1", 18116)
    client = TCPSocket.new("127.0.0.1", 18116)
    sock = server.accept
    client.close
    assert_raise(EOFError) { sock.readpartial(10) }
    assert_nil sock.read_nonblock(10, exception: false)
    sock.close; server.close
  end

  def test_pipe_read_nonblock_fills_given_buffer
    r, w = IO.pipe
    buf = +""
    assert_equal :wait_readable, r.read_nonblock(8, buf, exception: false)
    raised = nil
    begin
      r.read_nonblock(8)
    rescue IO::WaitReadable => e   # the module servers rescue by
      raised = e
    end
    assert_true raised.is_a?(IO::EAGAINWaitReadable)
    assert_true raised.is_a?(Errno::EAGAIN)
    w.write("\0")
    assert_equal "\0", r.read_nonblock(8, buf, exception: false)
    assert_equal "\0", buf
    assert_equal 1, w.write_nonblock("z")
    assert_equal r, r.to_io
    r.close; w.close
  end

  def test_wait_readable_answers_nil_when_idle_and_self_when_data_arrives
    server = TCPServer.new("127.0.0.1", 18117)
    client = TCPSocket.new("127.0.0.1", 18117)
    sock = server.accept
    start = Task.tick
    assert_nil sock.wait_readable(0.05)
    assert_true Task.tick - start >= 40   # it waited, instead of answering at the first tick
    client.write("x")
    assert_equal sock, sock.wait_readable(1)
    assert_equal client, client.wait_writable(1)
    sock.close; client.close; server.close
  end

  def test_other_tasks_run_during_wait_readable
    server = TCPServer.new("127.0.0.1", 18118)
    client = TCPSocket.new("127.0.0.1", 18118)
    sock = server.accept
    ticks = []
    t = Task.new { i = 0; while i < 10; ticks << Task.tick; sleep_ms 5; i += 1; end }
    sock.wait_readable(0.1)
    ran_meanwhile = ticks.size   # counted before join: the task ran during the wait, not after it
    t.join
    assert_true ran_meanwhile >= 5
    sock.close; client.close; server.close
  end
end
