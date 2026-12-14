# UNIXSocket and UNIXServer: the host build, where the sockets are IO
# objects over mruby-io, has them; the other builds skip these tests
# (picotest names the class after the file, so the class is defined
# everywhere and skips in setup).
require 'socket'

class UnixSocketTest < Picotest::Test
  def setup
    skip "sockets are not IO on this build" unless Object.const_defined?(:IO) && BasicSocket.ancestors.include?(IO)
  end

  # A path of our own under /tmp, new to this process: the all-gems test
  # binary has picoruby-vfs, whose File does not see the host filesystem,
  # so the tests neither look for a file there nor rely on removing one
  RUN = (Time.now.to_f * 1000).to_i.to_s

  def fresh_path(name)
    "/tmp/picoruby-unix-test-#{name}-#{RUN}.sock"
  end

  # Best effort: the host File removes it, a virtual one cannot
  def unlink(path)
    File.unlink(path)
  rescue StandardError
    nil
  end

  # IO.select's result once io is readable, or nil after about a second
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

  def test_hierarchy
    assert_true UNIXSocket.ancestors.include?(BasicSocket)
    assert_true UNIXSocket.ancestors.include?(IO)
    assert_equal UNIXSocket, UNIXServer.superclass
  end

  def test_pair_round_trip
    a, b = UNIXSocket.pair
    assert_true a.is_a?(UNIXSocket)
    assert_true b.is_a?(IO)
    assert_equal "", a.path
    assert_equal "", b.path
    a.write("hi")
    assert_equal "hi", b.read(2)
    b.puts("there")
    assert_equal "there\n", a.gets
    a.close; b.close
  end

  def test_socketpair_is_pair
    a, b = UNIXSocket.socketpair
    assert_true a.is_a?(UNIXSocket) && b.is_a?(UNIXSocket)
    a.close; b.close
  end

  def test_connect_to_nothing_raises_enoent
    path = fresh_path("nothing")
    assert_raise(Errno::ENOENT) { UNIXSocket.new(path) }
  end

  def test_path_too_long_raises_argument_error
    assert_raise(ArgumentError) { UNIXSocket.new("/tmp/" + "a" * 200) }
    assert_raise(ArgumentError) { UNIXServer.new("/tmp/" + "a" * 200) }
  end

  def test_server_accepts_a_client
    path = fresh_path("accept")
    server = UNIXServer.new(path)
    begin
      assert_true server.is_a?(UNIXServer)
      assert_equal path, server.path
      assert_equal ["AF_UNIX", path], server.addr
      client = UNIXSocket.new(path)
      sock = server.accept
      assert_true sock.is_a?(UNIXSocket)
      assert_false sock.is_a?(UNIXServer)
      assert_equal "", client.path
      assert_equal ["AF_UNIX", path], client.peeraddr
      assert_equal ["AF_UNIX", path], sock.addr
      assert_equal ["AF_UNIX", ""], sock.peeraddr
      assert_equal 5, client.send("hello", 0)
      assert_equal "hello", sock.read(5)
      sock.write("ab\n")
      assert_equal "ab\n", client.gets
      assert_true client.local_address.unix?
      assert_equal path, client.remote_address.unix_path
      sock.close; client.close
    ensure
      server.close
      unlink(path)
    end
  end

  def test_open_is_new
    path = fresh_path("open")
    server = UNIXServer.open(path)
    begin
      client = UNIXSocket.open(path)
      assert_true client.is_a?(UNIXSocket)
      client.close
    ensure
      server.close
      unlink(path)
    end
  end

  # IO.open's block form: the socket is yielded, the block's value
  # returned, and the socket closed afterwards
  def test_open_with_block_closes_the_socket
    path = fresh_path("openblock")
    server = UNIXServer.new(path)
    begin
      yielded = nil
      ret = UNIXSocket.open(path) { |s| yielded = s; :done }
      assert_equal :done, ret
      assert_true yielded.is_a?(UNIXSocket)
      assert_true yielded.closed?
    ensure
      server.close
      unlink(path)
    end
  end

  def test_server_open_takes_the_backlog
    path = fresh_path("openbacklog")
    server = UNIXServer.open(path, 10)
    begin
      assert_true server.is_a?(UNIXServer)
      assert_equal path, server.path
    ensure
      server.close
      unlink(path)
    end
  end

  def test_accept_nonblock_answers
    path = fresh_path("nonblock")
    server = UNIXServer.new(path)
    begin
      assert_nil server.accept_nonblock
      assert_equal :wait_readable, server.accept_nonblock(exception: false)
      client = UNIXSocket.new(path)
      sock = nil
      i = 0
      while sock.nil? && i < 100
        sock = server.accept_nonblock(exception: false)
        sock = nil if sock == :wait_readable
        i += 1
      end
      assert_true sock.is_a?(UNIXSocket)
      sock.close; client.close
    ensure
      server.close
      unlink(path)
    end
  end

  def test_select_sees_a_pending_connection
    path = fresh_path("select")
    server = UNIXServer.new(path)
    begin
      idle = IO.select([server], nil, nil, 0)
      assert_true idle.nil? || idle[0].empty?
      client = UNIXSocket.new(path)
      assert_equal [[server], [], []], select_readable(server)
      client.close
    ensure
      server.close
      unlink(path)
    end
  end

  def test_path_in_use_raises_eaddrinuse
    path = fresh_path("inuse")
    server = UNIXServer.new(path)
    begin
      assert_raise(Errno::EADDRINUSE) { UNIXServer.new(path) }
    ensure
      server.close
      unlink(path)
    end
  end

  def test_accept_nonblock_on_closed_server_raises_ioerror
    path = fresh_path("closed")
    server = UNIXServer.new(path)
    server.close
    begin
      assert_raise(IOError) { server.accept_nonblock }
    ensure
      unlink(path)
    end
  end

  # As CRuby: the file stays until its owner unlinks it, so a second
  # server cannot take the path after the first has closed
  def test_close_keeps_the_path
    path = fresh_path("keeps")
    server = UNIXServer.new(path)
    server.close
    begin
      assert_raise(Errno::EADDRINUSE) { UNIXServer.new(path) }
    ensure
      unlink(path)
    end
  end
end
