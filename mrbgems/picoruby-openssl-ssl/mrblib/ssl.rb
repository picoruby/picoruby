# CRuby's OpenSSL::SSL, for clients. The C side (src/openssl_ssl.c) never
# waits: it answers :wait_readable or :wait_writable, and the waiting is
# IO#wait_readable, which holds only the task that waits.
module OpenSSL
  module SSL
    class SSLError < OpenSSLError; end

    class SSLErrorWaitReadable < SSLError
      include IO::WaitReadable
    end

    class SSLErrorWaitWritable < SSLError
      include IO::WaitWritable
    end

    class SSLContext
      DEFAULT_PARAMS = {
        verify_mode: VERIFY_PEER,
        verify_hostname: true,
        options: (OP_ALL & ~OP_DONT_INSERT_EMPTY_FRAGMENTS) | OP_NO_COMPRESSION,
      }.freeze

      VERSIONS = {
        "SSL3" => SSL3_VERSION,
        "TLS1" => TLS1_VERSION,
        "TLS1_1" => TLS1_1_VERSION,
        "TLS1_2" => TLS1_2_VERSION,
        "TLS1_3" => TLS1_3_VERSION,
      }.freeze
      private_constant :VERSIONS

      attr_accessor :verify_hostname, :ca_file, :ca_path
      attr_reader :verify_depth, :alpn_protocols

      def initialize(version = nil)
        __init
        @verify_hostname = false
        self.ssl_version = version if version
      end

      # The defaults for a client that verifies the server, with params
      # over them. The authorities are those that the OpenSSL of the host
      # trusts, unless ca_file or ca_path names others.
      def set_params(params = {})
        params = DEFAULT_PARAMS.merge(params)
        self.options |= params.delete(:options) || 0
        names = params.keys
        i = 0
        n = names.size
        while i < n
          __send__("#{names[i]}=", params[names[i]])
          i += 1
        end
        @default_ca = true if verify_mode != VERIFY_NONE && !@ca_file && !@ca_path
        params
      end

      alias __freeze freeze
      private :__freeze

      # Ends the changes: the context freezes. SSLSocket.new calls it. true
      # the first time, and nil after that.
      def setup
        return nil if frozen?
        if @ca_file || @ca_path
          __load_ca(@ca_file, @ca_path)
        elsif @default_ca
          __load_default_ca
        end
        __freeze
        true
      end
      alias freeze setup

      def verify_depth=(depth)
        __verify_depth(depth) if depth
        @verify_depth = depth
      end

      def min_version=(version)
        __min_version(__version(version))
      end

      def max_version=(version)
        __max_version(__version(version))
      end

      # One version: :TLSv1_2, or :SSLv23 for any
      def ssl_version=(name)
        s = name.to_s
        s = s[0, s.size - 7].to_s if s.end_with?("_client", "_server")
        v = s == "SSLv23" ? 0 : (s.start_with?("TLSv") ? VERSIONS["TLS" + s[4, s.size].to_s] : nil)
        raise ArgumentError, "unknown SSL method '#{name}'" unless v
        __min_version(v)
        __max_version(v)
      end

      # The names as OpenSSL has them, in a String or an Array
      def ciphers=(list)
        __ciphers(__cipher_list(list)) if list
      end

      def ciphersuites=(list)
        __ciphersuites(__cipher_list(list)) if list
      end

      def alpn_protocols=(names)
        wire = "".b
        i = 0
        list = names || []
        n = list.size
        while i < n
          name = list[i].to_s
          size = name.bytesize
          raise SSLError, "ALPN protocol name must be 1 to 255 bytes" if size < 1 || 255 < size
          wire << size.chr << name.b
          i += 1
        end
        __alpn(wire)
        @alpn_protocols = names
      end

      # What is not here is refused: a connection made without it would be
      # less than what was asked for
      def cert=(v)
        __refuse("cert=", v)
      end

      def key=(v)
        __refuse("key=", v)
      end

      def extra_chain_cert=(v)
        __refuse("extra_chain_cert=", v)
      end

      def cert_store=(v)
        __refuse("cert_store=", v)
      end

      def verify_callback=(v)
        __refuse("verify_callback=", v)
      end

      def cert = nil
      def key = nil
      def cert_store = nil

      # OpenSSL limits only the age of a session, and none is reused here
      def timeout=(v)
        @timeout = v
      end
      alias ssl_timeout= timeout=

      attr_reader :timeout
      alias ssl_timeout timeout

      private

      def __refuse(name, v)
        raise NotImplementedError, "OpenSSL::SSL::SSLContext##{name} is not supported" if v
      end

      def __version(v)
        return 0 if v.nil?
        return v if v.is_a?(Integer)
        VERSIONS[v.to_s] || raise(ArgumentError, "unrecognized version #{v.inspect}")
      end

      def __cipher_list(list)
        return list.to_s unless list.is_a?(Array)
        # CRuby's takes what SSLSocket#cipher answers too, the name first
        names = [] #: Array[String]
        i = 0
        n = list.size
        while i < n
          e = list[i]
          names << (e.is_a?(Array) ? e[0] : e).to_s
          i += 1
        end
        names.join(":")
      end
    end

    # A TLS connection over an IO that is connected already
    class SSLSocket
      include Buffering

      attr_reader :io, :context, :hostname
      attr_accessor :sync_close
      alias to_io io

      def self.open(host, port, local_host = nil, local_port = nil, context: nil)
        raise NotImplementedError, "a local address is not supported" if local_host || local_port
        sock = TCPSocket.new(host, port)
        begin
          context ? new(sock, context) : new(sock)
        rescue
          sock.close
          raise
        end
      end

      def initialize(io, context = SSLContext.new)
        raise TypeError, "wrong argument type #{context.class} (expected OpenSSL/SSL/CTX)" unless context.is_a?(SSLContext)
        raise TypeError, "wrong argument type #{io.class} (expected File)" unless io.respond_to?(:to_io)
        @io = io
        @context = context
        @sync_close = false
        context.setup
        __init(io.to_io.fileno, context)
        __buffering_init
      end

      # The name for SNI, and to verify the certificate against when the
      # context has verify_hostname
      def hostname=(name)
        __hostname(name, name ? !!@context.verify_hostname : false)
        @hostname = name
      end

      def connect
        r = __try_handshake
        while r.is_a?(Symbol)
          __wait(r)
          r = __try_handshake
        end
        self
      end

      def connect_nonblock(exception: true)
        r = __try_handshake
        return self unless r.is_a?(Symbol)
        __would_block(r, exception)
      end

      def sysread(length, buf = nil)
        return __fill(buf, "") if length == 0
        r = __try_read(length)
        while r.is_a?(Symbol)
          __wait(r)
          r = __try_read(length)
        end
        raise EOFError, "end of file reached" if r.nil?
        data = r #: String
        __fill(buf, data)
      end

      def syswrite(str)
        str = str.to_s.dup # another task can change it while this one waits
        return 0 if str.empty?
        __begin_write
        begin
          r = __try_write(str, 0)
          while r.is_a?(Symbol)
            __wait(r)
            r = __try_write(str, 0)
          end
          written = r #: Integer
          written
        ensure
          @writing = false
        end
      end

      # Raises SSLError unless the certificate of the server is of hostname
      def post_connection_check(hostname)
        r = __peer_is(hostname)
        raise SSLError, "Peer verification enabled, but no certificate received." if r.nil?
        raise SSLError, "hostname \"#{hostname}\" does not match the server certificate" unless r
        true
      end

      # Ends the TLS connection, and closes the IO when sync_close
      def sysclose
        return if closed?
        __stop
        @io.close if @sync_close
        nil
      end

      def close_read = nil

      def close_write
        __stop unless closed?
        nil
      end

      def closed? = @io.closed?
      def fileno = @io.to_io.fileno
      def addr = @io.addr
      def peeraddr = @io.peeraddr
      def local_address = @io.local_address
      def remote_address = @io.remote_address
      def setsockopt(level, name, value) = @io.setsockopt(level, name, value)
      def getsockopt(level, name) = @io.getsockopt(level, name)

      def do_not_reverse_lookup=(v)
        @io.do_not_reverse_lookup = v
      end

      private

      # A closed IO has no descriptor (IOError); its number can be of
      # another stream by now, which the C side must not touch
      def __check_open
        @io.to_io.fileno
      end

      def __try_handshake
        __check_open
        __handshake
      end

      def __try_read(length)
        __check_open
        __read(length)
      end

      def __try_write(str, from)
        __check_open
        __write(str, from)
      end

      def __wait(what)
        io = @io.to_io
        what == :wait_readable ? io.wait_readable : io.wait_writable
      end

      def __would_block(what, exception)
        return what unless exception
        raise SSLErrorWaitReadable, "read would block" if what == :wait_readable
        raise SSLErrorWaitWritable, "write would block"
      end

      def __fill(buf, str)
        buf ? buf.replace(str) : str
      end
    end
  end
end
