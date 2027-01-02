# Sockets as IO objects: the host build, where mruby-io is in, has
# BasicSocket < IO; the other builds skip these tests (picotest names the
# class after the file, so the class is defined everywhere and skips in setup).
require 'socket'

class SocketIOTest < Picotest::Test
  def setup
    skip "sockets are not IO on this build" unless Object.const_defined?(:IO) && BasicSocket.ancestors.include?(IO)
  end

  # IO.select's result once io is readable, or nil after about a second.
  # It probes with a timeout of 0, which is mruby-io's own select.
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

  # Gives the other tasks turns until the block is true, for 10 seconds at
  # most. A sleep of a fixed length is too short on a slow machine.
  def wait_until
    i = 0
    until yield
      return false if i == 1000
      sleep_ms 10
      i += 1
    end
    true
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
    # The task ends the wait itself, after its last turn: the wait returns
    # only when the task ran to its end meanwhile. No count of turns in a
    # period, which depends on the tick and on how a sleep is rounded.
    ticks = 0
    t = Task.new { i = 0; while i < 5; ticks += 1; sleep_ms 5; i += 1; end; client.write("x") }
    assert_equal sock, sock.wait_readable(2)
    assert_equal 5, ticks
    t.join
    sock.close; client.close; server.close
  end

  # A connected pair: [server, client, accepted]
  def pair(port)
    server = TCPServer.new("127.0.0.1", port)
    client = TCPSocket.new("127.0.0.1", port)
    [server, client, server.accept]
  end

  # A peer that stops halfway through a line holds only the task reading
  # it: the reads in C waited in read(2), which held every task
  def test_gets_from_a_slow_peer_waits_on_its_task_only
    server, client, sock = pair(18119)
    lines = []
    reader = Task.new { lines << sock.gets; lines << sock.gets }
    ticks = 0
    ticker = Task.new { i = 0; while i < 5; ticks += 1; sleep_ms 5; i += 1; end }
    client.write("GET / HTTP/1.1\r\nHo")
    ticker.join                                    # another task ran to its end
    assert_equal 5, ticks
    wait_until { 0 < lines.size }
    assert_equal ["GET / HTTP/1.1\r\n"], lines   # and the second line is not complete
    client.write("st: x\r\n")
    reader.join
    assert_equal ["GET / HTTP/1.1\r\n", "Host: x\r\n"], lines
    sock.close; client.close; server.close
  end

  def test_read_and_readpartial_wait_on_their_task_only
    server, client, sock = pair(18120)
    got = []
    reader = Task.new { got << sock.readpartial(100); got << sock.read(6) }
    ticks = 0
    ticker = Task.new { i = 0; while i < 20; ticks += 1; sleep_ms 5; i += 1; end }
    sleep_ms 30
    assert_equal [], got
    client.write("ab")
    # If the next write came before readpartial, it would take those bytes
    # too, and read(6) would wait for bytes that never come.
    wait_until { 0 < got.size }
    assert_equal ["ab"], got
    client.write("cde")
    sleep_ms 30
    assert_equal ["ab"], got   # read(6) still waits for a sixth byte
    client.write("fgh")
    wait_until { got.size == 2 }
    assert_equal ["ab", "cdefgh"], got   # with the client still open
    client.close   # ends a read(6) that did not get its bytes
    reader.join
    ticker.join
    assert_true ticks >= 10
    assert_equal "", sock.read(0)
    assert_nil sock.read(1)      # the end
    sock.close; server.close
  end

  def test_local_and_remote_address_are_addrinfo
    server, client, sock = pair(18124)
    port = server.local_address.ip_port
    assert_equal(18124, port)
    assert_equal("127.0.0.1", server.local_address.ip_address)
    assert_equal(Socket::SOCK_STREAM, server.local_address.socktype)
    assert_equal(client.local_address.ip_port, sock.remote_address.ip_port)
    assert_equal(sock.local_address.ip_port, client.remote_address.ip_port)
    assert_equal("127.0.0.1:18124", client.remote_address.inspect_sockaddr)
    assert_equal("#<Addrinfo: 127.0.0.1:18124 TCP>", sock.local_address.inspect)
    sock.close; client.close; server.close
  end

  def test_local_address_of_a_udp_socket
    u = UDPSocket.new
    u.bind("127.0.0.1", 18125)
    ai = u.local_address
    assert_equal(["127.0.0.1", 18125], ai.ip_unpack)
    assert_equal(Socket::SOCK_DGRAM, ai.socktype)
    u.close
  end

  def test_remote_address_after_a_connect_by_name
    server = TCPServer.new("127.0.0.1", 18126)
    client = TCPSocket.new("localhost", 18126)
    sock = server.accept
    assert_equal("127.0.0.1", client.remote_address.ip_address)
    assert_equal(18126, client.remote_address.ip_port)
    sock.close; client.close; server.close
  end

  def test_remote_address_of_a_udp_socket_connected_by_name
    server = UDPSocket.new
    server.bind("127.0.0.1", 18127)
    u = UDPSocket.new
    u.connect("localhost", 18127)
    ai = u.remote_address
    assert_equal(["127.0.0.1", 18127], ai.ip_unpack)
    assert_equal(Socket::SOCK_DGRAM, ai.socktype)
    u.close; server.close
  end

  def test_addresses_of_a_closed_socket
    server, client, sock = pair(18128)
    client.close
    assert_raise(IOError) { client.remote_address }
    assert_raise(IOError) { client.local_address }
    sock.close; server.close
  end

  # A peer that reads nothing holds only the task writing to it
  def test_write_to_a_peer_that_does_not_read_waits_on_its_task_only
    server, client, sock = pair(18121)
    chunk = "x" * (256 * 1024)
    written = 0
    writer = Task.new { i = 0; while i < 64; written += sock.write(chunk); i += 1; end; sock.close }
    ticks = 0
    ticker = Task.new { i = 0; while i < 5; ticks += 1; sleep_ms 5; i += 1; end }
    ticker.join                                 # another task ran to its end
    assert_equal 5, ticks
    assert_true written < 64 * chunk.bytesize   # and the socket buffers are full
    total = 0
    begin
      while true
        total += client.readpartial(65536).bytesize
      end
    rescue EOFError
    end
    writer.join
    assert_equal 64 * chunk.bytesize, total
    assert_equal total, written
    client.close; server.close
  end

  def test_gets_of_a_line_longer_than_the_buffer
    server, client, sock = pair(18122)
    long = "a" * 5000
    reader = Task.new { sock.gets("\r\n") }
    client.write(long + "\r")
    sleep_ms 20
    client.write("\nnext\r\n")
    reader.join   # Task#value does not wait for the task
    assert_equal long + "\r\n", reader.value
    assert_equal "next\r\n", sock.gets("\r\n")
    sock.close; client.close; server.close
  end

  def test_gets_with_a_limit_and_to_the_end
    server, client, sock = pair(18123)
    client.write("abcdefgh\nrest")
    assert_equal "abc", sock.gets("\n", 3)
    assert_equal "defgh\n", sock.gets
    client.close
    assert_equal "rest", sock.gets
    assert_nil sock.gets
    assert_true sock.eof?
    sock.close; server.close
  end

  def test_buffered_bytes_answer_wait_readable_at_once
    server, client, sock = pair(18124)
    client.write("a\nb\n")
    assert_equal "a\n", sock.gets
    # the descriptor has nothing more; the buffer holds "b\n"
    assert_equal sock, sock.wait_readable(0)
    assert_true sock.ready?
    assert_equal "b", sock.getc
    assert_equal "\n".getbyte(0), sock.getbyte
    sock.close; client.close; server.close
  end

  def test_each_line_and_readlines
    server, client, sock = pair(18125)
    client.write("1\n2\n")
    client.close
    lines = []
    sock.each_line { |l| lines << l }
    assert_equal ["1\n", "2\n"], lines
    sock.close
    server2, client2, sock2 = pair(18126)
    client2.write("x\ny")
    client2.close
    assert_equal ["x\n", "y"], sock2.readlines
    assert_raise(EOFError) { sock2.readline }
    sock2.close; server2.close; server.close
  end

  def test_puts_print_and_shovel
    server, client, sock = pair(18127)
    sock.puts("a", ["b", ["c"]], nil)
    sock.print("d", 1)
    sock << "e" << 2
    sock.putc("f")
    sock.putc(0x67)
    sock.puts
    assert_equal "a\nb\nc\n\nd1e2fg\n", client.read(14)
    sock.close; client.close; server.close
  end

  # In a task, wait_readable parks the task on a queue (socket_io.c's table)
  # instead of the loop of probes the root context uses

  def test_wait_readable_in_a_task_parks_until_data_or_timeout
    server, client, sock = pair(18128)
    results = []
    waiter = Task.new do
      results << sock.wait_readable(0.05)   # nothing comes: nil
      results << sock.wait_readable(2)
    end
    wait_until { 0 < results.size }
    assert_equal [nil], results
    client.write("x")
    waiter.join
    assert_equal [nil, sock], results
    assert_equal "x", sock.readpartial(1)
    # the timed-out entry is out of the table: more data wakes nobody stale
    client.write("y")
    assert_equal sock, sock.wait_readable(1)
    sock.close; client.close; server.close
  end

  def test_many_tasks_wait_on_one_poll
    server = TCPServer.new("127.0.0.1", 18129)
    clients = []
    socks = []
    i = 0
    while i < 20
      clients << TCPSocket.new("127.0.0.1", 18129)
      socks << server.accept
      i += 1
    end
    lines = []
    tasks = socks.map { |s| Task.new { lines << s.gets } }
    sleep_ms 30
    assert_equal [], lines
    clients.each_with_index { |c, n| c.write("line#{n}\n") }
    tasks.each(&:join)
    assert_equal 20, lines.size
    assert_equal (0...20).map { |n| "line#{n}\n" }.sort, lines.sort
    socks.each(&:close); clients.each(&:close); server.close
  end

  def test_accept_in_a_task_wakes_on_a_connection
    server = TCPServer.new("127.0.0.1", 18130)
    accepted = nil
    acceptor = Task.new { accepted = server.accept }
    sleep_ms 30
    assert_nil accepted
    client = TCPSocket.new("127.0.0.1", 18130)
    acceptor.join
    assert_true accepted.is_a?(TCPSocket)
    accepted.write("hi")
    assert_equal "hi", client.read(2)
    accepted.close; client.close; server.close
  end

  def test_a_close_from_another_task_ends_the_wait
    server, client, sock = pair(18131)
    result = :none
    started = false
    waiter = Task.new { started = true; result = sock.wait_readable(5) }
    wait_until { started }
    sleep_ms 30
    start = Task.tick
    sock.close
    waiter.join
    assert_true Task.tick - start < 1000   # well before the 5 s timeout
    assert_equal sock, result
    client.close; server.close
  end

  # IO.select (mrblib_io/io_select.rb)

  def test_select_in_a_task_parks_until_data_and_others_run
    server, client, sock = pair(18132)
    result = :none
    selector = Task.new { result = IO.select([sock], nil, nil, 2) }
    ticks = 0
    ticker = Task.new { i = 0; while i < 5; ticks += 1; sleep_ms 5; i += 1; end }
    ticker.join                 # another task ran to its end
    assert_equal 5, ticks
    assert_equal :none, result   # and select still waits
    client.write("x")
    selector.join
    assert_equal [[sock], [], []], result
    sock.close; client.close; server.close
  end

  def test_select_times_out_with_nil
    server, client, sock = pair(18133)
    result = :none
    elapsed = 0
    selector = Task.new do
      start = Task.tick
      result = IO.select([sock], nil, nil, 0.05)
      elapsed = Task.tick - start
    end
    selector.join
    assert_nil result
    assert_true elapsed >= 40
    start = Task.tick
    assert_nil IO.select([sock], nil, nil, 0.05)   # the root context too
    assert_true Task.tick - start >= 40
    assert_nil IO.select(nil, nil, nil, 0.02)        # no descriptor: a sleep
    sock.close; client.close; server.close
  end

  def test_select_on_a_pipe_and_for_writing
    r, w = IO.pipe
    result = :none
    selector = Task.new { result = IO.select([r], nil, nil, 2) }
    sleep_ms 30
    assert_equal :none, result
    w.write("p")
    selector.join
    assert_equal [[r], [], []], result
    assert_equal [[], [w], []], IO.select(nil, [w], nil, 1)
    r.close; w.close
  end

  def test_select_answers_buffered_bytes_at_once
    server, client, sock = pair(18134)
    client.write("one\ntwo\n")
    assert_equal "one\n", sock.gets   # "two\n" stays in the read buffer
    result = nil
    elapsed = 0
    selector = Task.new do
      start = Task.tick
      result = IO.select([sock], nil, nil, 2)
      elapsed = Task.tick - start
    end
    selector.join
    assert_equal [[sock], [], []], result
    assert_true elapsed < 100
    assert_equal "two\n", sock.gets
    sock.close; client.close; server.close
  end

  def test_io_wait_and_io_nonblock_are_built_in
    assert_false require("io/wait")
    assert_false require("io/nonblock")
  end

  def test_nonblock_sets_and_clears_the_flag
    r, w = IO.pipe
    assert_false r.nonblock?
    r.nonblock = true
    assert_true r.nonblock?
    # the descriptor has the flag: read(2) answers EAGAIN instead of waiting
    assert_raise(Errno::EAGAIN) { r.sysread(1) }
    r.nonblock = false
    assert_false r.nonblock?
    r.close; w.close
  end

  def test_nonblock_block_restores_the_flag
    r, w = IO.pipe
    seen = nil
    r.nonblock { |io| seen = io.nonblock? }
    assert_true seen
    assert_false r.nonblock?
    r.nonblock = true
    assert_raise(RuntimeError) { r.nonblock(false) { raise "in the block" } }
    assert_true r.nonblock?
    r.close; w.close
  end

  # the socket's reads and writes wait on the task whatever the flag says
  def test_a_nonblock_socket_still_reads_and_writes
    server, client, sock = pair(18135)
    sock.nonblock = true
    client.nonblock = true
    reader = Task.new { sock.gets }
    sleep_ms 30
    client.write("line\n")
    reader.join
    assert_equal "line\n", reader.value
    sock.write("back\n")
    assert_equal "back\n", client.gets
    sock.close; client.close; server.close
  end
end
