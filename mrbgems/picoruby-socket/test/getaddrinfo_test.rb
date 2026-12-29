# Socket.getaddrinfo: the build where sockets are IO objects; the other
# builds skip these tests. Numeric addresses only, but for localhost.
require 'socket'

class GetaddrinfoTest < Picotest::Test
  def setup
    skip "sockets are not IO on this build" unless Object.const_defined?(:IO) && BasicSocket.ancestors.include?(IO)
  end

  def entry(address, port = 80)
    [["AF_INET", port, address, address, Socket::AF_INET, Socket::SOCK_STREAM, Socket::IPPROTO_TCP]]
  end

  def test_integers
    assert_equal entry("127.0.0.1"), Socket.getaddrinfo("127.0.0.1", 80, Socket::AF_INET, Socket::SOCK_STREAM)
  end

  def test_names
    assert_equal entry("127.0.0.1"), Socket.getaddrinfo("127.0.0.1", "80", :INET, :STREAM)
    assert_equal entry("127.0.0.1"), Socket.getaddrinfo("127.0.0.1", "80", "AF_INET", "SOCK_STREAM")
  end

  def test_localhost
    # Linux may list it twice
    assert_equal entry("127.0.0.1"), Socket.getaddrinfo("localhost", 80, :INET, :STREAM).uniq
  end

  def test_family_names
    assert_equal entry("127.0.0.1"), Socket.getaddrinfo("127.0.0.1", 80, :PF_INET, :STREAM)
  end

  def test_canonical_name
    e = Socket.getaddrinfo("localhost", 80, :INET, :STREAM, nil, Socket::AI_CANONNAME)[0]
    # the first name the host has for it, which may be another one
    assert_true e[2] != "127.0.0.1"
    assert_equal "127.0.0.1", e[3]
  end

  def test_any_type
    list = Socket.getaddrinfo("127.0.0.1", 80)
    assert_true list.include?(entry("127.0.0.1")[0])
    assert_true list.any? { |e| e[5] == Socket::SOCK_DGRAM && e[6] == Socket::IPPROTO_UDP }
  end

  def test_protocol
    list = Socket.getaddrinfo("127.0.0.1", 80, nil, :STREAM, Socket::IPPROTO_TCP)
    assert_equal entry("127.0.0.1"), list
  end

  def test_no_service
    assert_equal entry("127.0.0.1", 0), Socket.getaddrinfo("127.0.0.1", nil, :INET, :STREAM)
  end

  def test_no_host
    assert_equal entry("127.0.0.1"), Socket.getaddrinfo(nil, 80, :INET, :STREAM)
    assert_equal entry("0.0.0.0"), Socket.getaddrinfo(nil, 80, :INET, :STREAM, nil, Socket::AI_PASSIVE)
  end

  def test_special_hosts
    assert_equal entry("0.0.0.0"), Socket.getaddrinfo("", 80, :INET, :STREAM)
    assert_equal entry("0.0.0.0"), Socket.getaddrinfo("<any>", 80, :INET, :STREAM)
    assert_equal entry("255.255.255.255"), Socket.getaddrinfo("<broadcast>", 80, :INET, :STREAM)
    assert_equal entry("127.0.0.1"), Socket.getaddrinfo(0x7f000001, 80, :INET, :STREAM)
    assert_equal entry("255.255.255.255"), Socket.getaddrinfo(-1, 80, :INET, :STREAM)
    assert_raise(RangeError) { Socket.getaddrinfo(4294967296, 80, :INET, :STREAM) }
    assert_raise(RangeError) { Socket.getaddrinfo(-2147483649, 80, :INET, :STREAM) }
  end

  def test_ipv6
    list = Socket.getaddrinfo("::1", 80, nil, :STREAM)
    assert_equal [["AF_INET6", 80, "::1", "::1", Socket::AF_INET6, Socket::SOCK_STREAM, Socket::IPPROTO_TCP]], list
  end

  def test_reverse_lookup
    assert_equal entry("127.0.0.1"), Socket.getaddrinfo("127.0.0.1", 80, :INET, :STREAM, nil, nil, :numeric)
    # what the name is depends on the host, which has one with an entry here
    e = Socket.getaddrinfo("127.0.0.1", 80, :INET, :STREAM, nil, nil, true)[0]
    hosts = File.exist?("/etc/hosts") ? File.read("/etc/hosts") : ""
    assert_true e[2] != "127.0.0.1" if hosts.split("\n").any? { |line| line.split[0] == "127.0.0.1" }
    assert_equal "127.0.0.1", e[3]
  end

  def test_do_not_reverse_lookup
    assert_equal true, Socket.do_not_reverse_lookup
    server = TCPServer.new("127.0.0.1", 0)
    assert_equal true, server.do_not_reverse_lookup
    server.do_not_reverse_lookup = nil
    assert_equal false, server.do_not_reverse_lookup
    name = Socket.getaddrinfo("127.0.0.1", 80, :INET, :STREAM, nil, nil, true)[0][2]
    BasicSocket.do_not_reverse_lookup = nil
    assert_equal false, Socket.do_not_reverse_lookup
    assert_equal name, Socket.getaddrinfo("127.0.0.1", 80, :INET, :STREAM)[0][2]
    assert_equal entry("127.0.0.1"), Socket.getaddrinfo("127.0.0.1", 80, :INET, :STREAM, nil, nil, false)
  ensure
    BasicSocket.do_not_reverse_lookup = true
    server&.close
  end

  def test_errors
    assert_raise(SocketError) { Socket.getaddrinfo(nil, nil) }
    assert_raise(SocketError) { Socket.getaddrinfo("::1", 80, :INET, nil, nil, Socket::AI_NUMERICHOST) }
    assert_raise(SocketError) { Socket.getaddrinfo("127.0.0.1", 80, :NOPE) }
    assert_raise(SocketError) { Socket.getaddrinfo("127.0.0.1", 80, :INET, :NOPE) }
    assert_raise(ArgumentError) { Socket.getaddrinfo("a\0b", 80) }
    assert_raise(ArgumentError) { Socket.getaddrinfo("127.0.0.1", 80, nil, nil, nil, nil, :nope) }
  end
end
