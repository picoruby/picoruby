# The address of an IP socket, as CRuby's Addrinfo has it: what
# BasicSocket#remote_address and #local_address answer, and what
# Addrinfo.tcp and Addrinfo.udp make. The host is kept as given: there is
# no name resolution, no UNIX socket and no packed sockaddr.
class Addrinfo
  def self.tcp(host, port)
    new(host, port, Socket::SOCK_STREAM, Socket::IPPROTO_TCP)
  end

  def self.udp(host, port)
    new(host, port, Socket::SOCK_DGRAM, Socket::IPPROTO_UDP)
  end

  # CRuby's Addrinfo.new takes a sockaddr; this one takes its parts
  def initialize(address, port, socktype, protocol)
    @address = address.to_s
    @port = port.to_i
    @socktype = socktype
    @protocol = protocol
  end

  attr_reader :socktype, :protocol

  def afamily
    ipv6? ? Socket::AF_INET6 : Socket::AF_INET
  end

  def pfamily
    ipv6? ? Socket::PF_INET6 : Socket::PF_INET
  end

  def ip?
    true
  end

  def ipv4?
    !ipv6?
  end

  def ipv6?
    !@address.index(":").nil?
  end

  def unix?
    false
  end

  def ip_address
    @address
  end

  def ip_port
    @port
  end

  def ip_unpack
    [@address, @port]
  end

  def inspect_sockaddr
    ipv6? ? "[#{@address}]:#{@port}" : "#{@address}:#{@port}"
  end

  def inspect
    proto = @socktype == Socket::SOCK_DGRAM ? "UDP" : "TCP"
    "#<Addrinfo: #{inspect_sockaddr} #{proto}>"
  end
end
