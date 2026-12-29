# The address of an IP socket, as CRuby's Addrinfo has it: what
# BasicSocket#remote_address and #local_address answer, and what
# Addrinfo.tcp and Addrinfo.udp make, and Addrinfo.unix for a UNIX socket's
# path. The host is kept as given: there is no name resolution and no packed
# sockaddr.
class Addrinfo
  def self.tcp(host, port)
    new(host, port, Socket::SOCK_STREAM, Socket::IPPROTO_TCP)
  end

  def self.udp(host, port)
    new(host, port, Socket::SOCK_DGRAM, Socket::IPPROTO_UDP)
  end

  # The address of a UNIX socket: its path
  def self.unix(path, socktype = Socket::SOCK_STREAM)
    new(path, 0, socktype, 0, true)
  end

  # CRuby's Addrinfo.new takes a sockaddr; this one takes its parts. With
  # unix true the address is a UNIX socket's path (Addrinfo.unix makes one).
  def initialize(address, port, socktype, protocol, unix = false)
    @address = address.to_s
    @port = port.to_i
    @socktype = socktype
    @protocol = protocol
    @unix = unix
  end

  attr_reader :socktype, :protocol

  # AF_UNIX is 1 on every POSIX platform; the builds with no such socket
  # (lwIP) define no constant for it and answer the number
  AF_UNIX = Socket.const_defined?(:AF_UNIX) ? Socket::AF_UNIX : 1

  def afamily
    return AF_UNIX if @unix
    ipv6? ? Socket::AF_INET6 : Socket::AF_INET
  end

  def pfamily
    return AF_UNIX if @unix
    ipv6? ? Socket::PF_INET6 : Socket::PF_INET
  end

  def ip?
    !@unix
  end

  def ipv4?
    !ipv6?
  end

  def ipv6?
    !@address.index(":").nil?
  end

  def unix?
    @unix ? true : false
  end

  def unix_path
    @address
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
    return @address if @unix
    ipv6? ? "[#{@address}]:#{@port}" : "#{@address}:#{@port}"
  end

  def inspect
    if @unix
      type = Socket::SOCK_DGRAM == @socktype ? "SOCK_DGRAM" : "SOCK_STREAM"
      return "#<Addrinfo: #{@address} #{type}>"
    end
    proto = @socktype == Socket::SOCK_DGRAM ? "UDP" : "TCP"
    "#<Addrinfo: #{inspect_sockaddr} #{proto}>"
  end
end
