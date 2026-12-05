# Socket: the constants (C) and, where the sockets are IO objects, the
# class methods of CRuby's that servers set their listeners up with.
if Object.const_defined?(:IO) && BasicSocket.ancestors.include?(IO)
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
  end
end
