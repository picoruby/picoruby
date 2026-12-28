# Socket: the constants (C) and, where the sockets are IO objects, the
# class methods of CRuby's that servers set their listeners up with.
class Socket
  # Listening sockets for host and port, one here (IPv4): an Array of
  # Socket. With a block they are yielded and closed afterwards, and the
  # block's value is answered. As CRuby's, the host may be left out:
  # tcp_server_sockets(port) or tcp_server_sockets(host, port).
  def self.tcp_server_sockets(host_or_port, port = nil)
    host = port ? host_or_port : nil
    port ||= host_or_port
    # @type var host: String?
    # @type var port: Integer
    sockets = [Socket.for_fd(TCPServer.__listen(host, port, 5), "r+")]
    return sockets unless block_given?
    begin
      yield sockets
    ensure
      i = 0
      n = sockets.size
      while i < n
        sock = sockets[i]
        sock.close unless sock.closed?
        i += 1
      end
    end
  end

  # The addresses of a host and a service, as getaddrinfo(3) finds them: an
  # Array of [family name, port, host, address, family, socktype, protocol].
  # The family and the type are an Integer or a name (:INET, "AF_INET"). The
  # host is the address again unless reverse_lookup is true or :hostname, or
  # nil with BasicSocket.do_not_reverse_lookup off.
  def self.getaddrinfo(host, service, family = nil, socktype = nil, protocol = nil, flags = nil, reverse_lookup = nil)
    reverse = case reverse_lookup
              when true, :hostname then true
              when false, :numeric then false
              when nil then !BasicSocket.do_not_reverse_lookup
              else raise ArgumentError, "invalid reverse_lookup flag: #{reverse_lookup.inspect}"
              end
    if host.is_a?(Integer)
      # an unsigned int, which takes the negative ones too
      raise RangeError, "integer #{host} out of the range of an IPv4 address" if host < -2147483648 || 4294967295 < host
      host = "#{host >> 24 & 255}.#{host >> 16 & 255}.#{host >> 8 & 255}.#{host & 255}"
    elsif host == "" || host == "<any>"
      host = "0.0.0.0"
    elsif host == "<broadcast>"
      host = "255.255.255.255"
    end
    service = service.to_s if service.is_a?(Integer)
    __getaddrinfo(host, service, Option.__family(family || 0), Option.__socktype(socktype || 0),
                  protocol || 0, flags || 0, reverse)
  end
end
