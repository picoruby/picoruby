# setsockopt, getsockopt and the local address of TCPSocket.new: the build
# where sockets are IO objects; the other builds skip these tests.
require 'socket'

class SocketOptionTest < Picotest::Test
  def setup
    skip "sockets are not IO on this build" unless Object.const_defined?(:IO) && BasicSocket.ancestors.include?(IO)
    @server = TCPServer.new("127.0.0.1", 0)
    @port = @server.addr[1]
    @sock = TCPSocket.new("127.0.0.1", @port)
  end

  def teardown
    @sock.close if @sock && !@sock.closed?
    @server.close if @server && !@server.closed?
  end

  def test_nodelay
    assert_false @sock.getsockopt(Socket::IPPROTO_TCP, Socket::TCP_NODELAY).bool
    assert_equal 0, @sock.setsockopt(Socket::IPPROTO_TCP, Socket::TCP_NODELAY, 1)
    opt = @sock.getsockopt(Socket::IPPROTO_TCP, Socket::TCP_NODELAY)
    assert_true opt.bool
    assert_true opt.int != 0
    @sock.setsockopt(Socket::IPPROTO_TCP, Socket::TCP_NODELAY, 0)
    assert_equal 0, @sock.getsockopt(Socket::IPPROTO_TCP, Socket::TCP_NODELAY).int
  end

  def test_true_and_false
    @sock.setsockopt(Socket::SOL_SOCKET, Socket::SO_KEEPALIVE, true)
    assert_true @sock.getsockopt(Socket::SOL_SOCKET, Socket::SO_KEEPALIVE).bool
    @sock.setsockopt(Socket::SOL_SOCKET, Socket::SO_KEEPALIVE, false)
    assert_false @sock.getsockopt(Socket::SOL_SOCKET, Socket::SO_KEEPALIVE).bool
  end

  def test_names
    @sock.setsockopt(:TCP, :NODELAY, true)
    assert_true @sock.getsockopt("IPPROTO_TCP", "TCP_NODELAY").bool
    @sock.setsockopt("SOL_SOCKET", "SO_KEEPALIVE", true)
    assert_true @sock.getsockopt(:SOCKET, :KEEPALIVE).bool
  end

  def test_names_of_the_ip_level
    @sock.setsockopt(:IP, :TTL, 33)
    assert_equal 33, @sock.getsockopt(Socket::IPPROTO_IP, Socket::IP_TTL).int
    assert_equal 33, @sock.getsockopt("IPPROTO_IP", "IP_TTL").int
  end

  # an Integer too large for a C int is an error, not its low bits
  def test_out_of_range
    big = 4294967296
    assert_raise(RangeError) { @sock.setsockopt(:SOCKET, :KEEPALIVE, big) }
    assert_raise(RangeError) { @sock.setsockopt(big + Socket::SOL_SOCKET, Socket::SO_KEEPALIVE, 1) }
    assert_raise(RangeError) { @sock.setsockopt(Socket::SOL_SOCKET, big + Socket::SO_KEEPALIVE, 1) }
    assert_raise(RangeError) { @sock.getsockopt(Socket::SOL_SOCKET, big + Socket::SO_KEEPALIVE) }
    assert_raise(RangeError) { Socket::Option.int(:INET, :SOCKET, :KEEPALIVE, big) }
  end

  def test_unknown_names
    assert_raise(SocketError) { @sock.setsockopt(:NOPE, :KEEPALIVE, 1) }
    assert_raise(SocketError) { @sock.setsockopt(:SOCKET, :NOPE, 1) }
    assert_raise(SocketError) { @sock.getsockopt(:TCP, :KEEPALIVE_) }
  end

  # a struct is a String of its bytes: here struct linger, two ints
  def test_string_value
    on = Socket::Option.int(:INET, :SOCKET, :LINGER, 1).data
    five = Socket::Option.int(:INET, :SOCKET, :LINGER, 5).data
    @sock.setsockopt(Socket::SOL_SOCKET, Socket::SO_LINGER, on + five)
    data = @sock.getsockopt(Socket::SOL_SOCKET, Socket::SO_LINGER).data
    assert_equal 8, data.bytesize
    assert_equal five, data.byteslice(4, 4)
  end

  def test_option_object
    opt = Socket::Option.bool(:INET, :SOCKET, :KEEPALIVE, true)
    assert_equal [Socket::AF_INET, Socket::SOL_SOCKET, Socket::SO_KEEPALIVE], [opt.family, opt.level, opt.optname]
    assert_equal 4, opt.data.bytesize
    assert_equal 1, opt.int
    assert_equal(-2, Socket::Option.int(:INET, :SOCKET, :KEEPALIVE, -2).int)
    assert_equal 0, @sock.setsockopt(opt)
    got = @sock.getsockopt(:SOCKET, :KEEPALIVE)
    assert_true got.bool
    assert_equal [Socket::AF_INET, Socket::SOL_SOCKET, Socket::SO_KEEPALIVE], [got.family, got.level, got.optname]
  end

  def test_int_of_another_size
    assert_raise(TypeError) { Socket::Option.new(:INET, :SOCKET, :KEEPALIVE, "ab").int }
    # some options are one byte: bool reads them, int does not
    assert_true Socket::Option.new(:INET, :SOCKET, :KEEPALIVE, "\x01").bool
    assert_false Socket::Option.new(:INET, :SOCKET, :KEEPALIVE, "\x00").bool
    assert_raise(TypeError) { Socket::Option.new(:INET, :SOCKET, :KEEPALIVE, "\x01").int }
    assert_raise(TypeError) { Socket::Option.new(:INET, :SOCKET, :KEEPALIVE, "ab").bool }
  end

  def test_bad_arguments
    assert_raise(TypeError) { @sock.setsockopt(:SOCKET, :KEEPALIVE, nil) }
    assert_raise(ArgumentError) { @sock.setsockopt(:SOCKET, :KEEPALIVE) }
    assert_raise(Errno::ENOPROTOOPT) { @sock.setsockopt(Socket::SOL_SOCKET, 99999, 1) }
    assert_raise(Errno::ENOPROTOOPT) { @sock.getsockopt(Socket::SOL_SOCKET, 99999) }
  end

  def test_closed_socket
    @sock.close
    assert_raise(IOError) { @sock.setsockopt(:SOCKET, :KEEPALIVE, true) }
    assert_raise(IOError) { @sock.getsockopt(:SOCKET, :KEEPALIVE) }
  end

  def test_other_sockets
    udp = UDPSocket.new
    udp.setsockopt(:SOCKET, :BROADCAST, true)
    assert_true udp.getsockopt(:SOCKET, :BROADCAST).bool
    udp.close
    a, b = UNIXSocket.pair
    assert_equal Socket::SOCK_STREAM, a.getsockopt(:SOCKET, :TYPE).int
    assert_equal Socket::AF_UNIX, a.getsockopt(:SOCKET, :TYPE).family
    # the family is the descriptor's, whatever class it is wrapped in
    wrapped = Socket.for_fd(a.fileno)
    wrapped.autoclose = false
    assert_equal Socket::AF_UNIX, wrapped.getsockopt(:SOCKET, :TYPE).family
    a.close; b.close
  end

  def test_local_address
    other = TCPServer.new("127.0.0.1", 0)
    free = other.addr[1]
    other.close
    c = TCPSocket.new("127.0.0.1", @port, "127.0.0.1", free)
    assert_equal ["127.0.0.1", free], [c.local_address.ip_address, c.addr[1]]
    c.close
    c = TCPSocket.open("127.0.0.1", @port, "localhost")
    assert_equal "127.0.0.1", c.local_address.ip_address
    c.close
  end

  def test_local_address_left_out
    c = TCPSocket.open("127.0.0.1", @port, nil, nil)
    assert_equal @port, c.remote_port
    c.close
  end

  def test_open_with_a_block
    seen = nil
    answer = TCPSocket.open("127.0.0.1", @port, "127.0.0.1") do |c|
      seen = c
      c.local_address.ip_address
    end
    assert_equal "127.0.0.1", answer
    assert_true seen.closed?
  end

  def test_local_address_not_of_this_host
    assert_raise(Errno::EADDRNOTAVAIL) { TCPSocket.new("127.0.0.1", @port, "192.0.2.1", 0) }
    assert_raise(ArgumentError) { TCPSocket.new("127.0.0.1", @port, nil, 65536) }
  end

  # port 0 fails before connect(2); the descriptor is closed there too
  def test_failed_connect_leaves_no_descriptor
    before = descriptor
    failed = 0
    3.times do
      TCPSocket.new("127.0.0.1", 0)
    rescue StandardError
      failed += 1
    end
    3.times do
      TCPSocket.new("127.0.0.1", 0, "127.0.0.1", 0)
    rescue StandardError
      failed += 1
    end
    assert_equal 6, failed
    assert_equal before, descriptor
  end

  # the number that the next descriptor gets
  def descriptor
    s = UDPSocket.new
    n = s.fileno
    s.close
    n
  end
end
