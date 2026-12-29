require 'socket'

# The expected values are CRuby's Addrinfo
class AddrinfoTest < Picotest::Test
  def test_tcp
    ai = Addrinfo.tcp("127.0.0.1", 80)
    assert_equal("127.0.0.1", ai.ip_address)
    assert_equal(80, ai.ip_port)
    assert_equal(["127.0.0.1", 80], ai.ip_unpack)
    assert_equal(Socket::AF_INET, ai.afamily)
    assert_equal(Socket::PF_INET, ai.pfamily)
    assert_equal(Socket::SOCK_STREAM, ai.socktype)
    assert_equal(Socket::IPPROTO_TCP, ai.protocol)
    assert_equal("#<Addrinfo: 127.0.0.1:80 TCP>", ai.inspect)
    assert_equal("127.0.0.1:80", ai.inspect_sockaddr)
  end

  def test_udp
    ai = Addrinfo.udp("192.168.0.1", 53)
    assert_equal(Socket::SOCK_DGRAM, ai.socktype)
    assert_equal(Socket::IPPROTO_UDP, ai.protocol)
    assert_equal("#<Addrinfo: 192.168.0.1:53 UDP>", ai.inspect)
  end

  def test_ipv6
    ai = Addrinfo.tcp("::1", 8080)
    assert_true(ai.ipv6?)
    assert_false(ai.ipv4?)
    assert_equal(Socket::AF_INET6, ai.afamily)
    assert_equal("[::1]:8080", ai.inspect_sockaddr)
    assert_equal("#<Addrinfo: [::1]:8080 TCP>", ai.inspect)
  end

  def test_predicates
    ai = Addrinfo.tcp("10.0.0.1", 1)
    assert_true(ai.ip?)
    assert_true(ai.ipv4?)
    assert_false(ai.ipv6?)
    assert_false(ai.unix?)
  end

def test_unix
  ai = Addrinfo.unix("/tmp/sock")
  assert_true(ai.unix?)
  assert_false(ai.ip?)
  assert_equal("/tmp/sock", ai.unix_path)
  # AF_UNIX is 1 on every POSIX platform; the builds without the constant
  # (lwIP, where there is no such socket) answer the same number
  assert_equal(Socket.const_defined?(:AF_UNIX) ? Socket::AF_UNIX : 1, ai.afamily)
  assert_equal(Socket::SOCK_STREAM, ai.socktype)
  assert_equal("#<Addrinfo: /tmp/sock SOCK_STREAM>", ai.inspect)
  assert_equal("/tmp/sock", ai.inspect_sockaddr)
end

  def test_a_port_given_as_a_string
    assert_equal(443, Addrinfo.tcp("127.0.0.1", "443").ip_port)
  end
end
