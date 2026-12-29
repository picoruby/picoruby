require "openssl"
require "socket"

# Against `openssl s_server -rev`, which answers each line reversed. The
# tests that need it are skipped where there is no openssl command.
class OpenSSLSSLTest < Picotest::Test
  DIR = "/tmp/picoruby-openssl-ssl-test"
  PORT = 18443
  SSL = OpenSSL::SSL

  def sh(command)
    IO.popen(command) { |io| io.read }
  end

  def setup
    @socks = []
  end

  def teardown
    @socks.each { |s| s.close unless s.closed? }
    if @server
      sh("kill -KILL #{@server.pid} 2>/dev/null; true") # it can be stopped
      @server.close
      @server = nil
    end
  end

  def openssl?
    0 < sh("command -v openssl; true").size
  end

  # A certificate for localhost and 127.0.0.1, signed by itself. The shell
  # looks for it: File is that of picoruby-vfs in some builds. It is made
  # again when it is about to expire.
  def cert
    pem = "#{DIR}/cert.pem"
    sh("openssl x509 -checkend 3600 -noout -in #{pem} >/dev/null 2>&1 || " \
       "(mkdir -p #{DIR}; openssl req -x509 -newkey rsa:2048 -nodes -days 2 " \
       "-keyout #{DIR}/key.pem -out #{pem} -subj /CN=localhost " \
       "-addext subjectAltName=DNS:localhost,IP:127.0.0.1 2>/dev/null)")
    pem
  end

  def serve(options = "-rev")
    c = cert
    @server = IO.popen("exec openssl s_server -accept #{PORT} -cert #{c} -key #{DIR}/key.pem #{options} 2>/dev/null", "r")
    # it says so once it listens, and ends when the port is taken
    while line = @server.gets
      return if line.start_with?("ACCEPT")
    end
    raise "openssl s_server did not start on port #{PORT}"
  end

  def tcp
    s = TCPSocket.new("127.0.0.1", PORT)
    @socks << s
    s
  end

  def verifying(params = {})
    ctx = SSL::SSLContext.new
    ctx.set_params({ ca_file: cert }.merge(params))
    ctx
  end

  def connect(ctx = verifying, name = "localhost")
    ssl = SSL::SSLSocket.new(tcp, ctx)
    ssl.sync_close = true
    ssl.hostname = name
    ssl.connect
    @socks << ssl
    ssl
  end

  def message(klass)
    yield
    nil
  rescue klass => e
    e.message
  end

  def test_constants_and_errors
    assert_equal 0, SSL::VERIFY_NONE
    assert_equal 1, SSL::VERIFY_PEER
    assert_equal 0x303, SSL::TLS1_2_VERSION
    assert_equal 0x304, SSL::TLS1_3_VERSION
    assert_equal OpenSSL::OpenSSLError, SSL::SSLError.superclass
    assert_equal SSL::SSLError, SSL::SSLErrorWaitReadable.superclass
    assert_true SSL::SSLErrorWaitReadable.include?(IO::WaitReadable)
    assert_true SSL::SSLErrorWaitWritable.include?(IO::WaitWritable)
  end

  def test_context_defaults
    ctx = SSL::SSLContext.new
    assert_equal SSL::VERIFY_NONE, ctx.verify_mode
    assert_equal false, ctx.verify_hostname
    assert_nil ctx.ca_file
  end

  # freeze is setup
  def test_context_freeze
    ctx = SSL::SSLContext.new
    ctx.ca_file = "/nonexistent"
    assert_raise(SSL::SSLError) { ctx.freeze }
    assert_false ctx.frozen?
    return unless openssl?
    serve
    ctx = verifying
    ctx.freeze
    assert_true ctx.frozen?
    assert_nil ctx.setup
    ssl = connect(ctx)
    ssl.puts "ok"
    assert_equal "ko\n", ssl.gets
  end

  def test_set_params
    ctx = SSL::SSLContext.new
    params = ctx.set_params(verify_depth: 3)
    assert_equal 3, params[:verify_depth]
    assert_equal SSL::VERIFY_PEER, ctx.verify_mode
    assert_equal true, ctx.verify_hostname
    assert_equal SSL::OP_NO_COMPRESSION, ctx.options & SSL::OP_NO_COMPRESSION
    assert_raise(NoMethodError) { ctx.set_params(no_such_thing: 1) }
  end

  def test_context_is_frozen_by_use
    ctx = SSL::SSLContext.new
    assert_equal true, ctx.setup
    assert_nil ctx.setup
    assert_true ctx.frozen?
    assert_raise(FrozenError) { ctx.verify_mode = SSL::VERIFY_PEER }
    assert_raise(FrozenError) { ctx.ca_file = "x" }
    assert_raise(FrozenError) { ctx.min_version = :TLS1_2 }
  end

  def test_context_bad_values
    ctx = SSL::SSLContext.new
    assert_raise(SSL::SSLError) { ctx.ciphers = "NO-SUCH-CIPHER" }
    assert_raise(ArgumentError) { ctx.min_version = :TLS9 }
    ctx.ca_file = "/no/such/file.pem"
    assert_raise(SSL::SSLError) { ctx.setup }
  end

  # what a connection would be made without is refused, not left out
  def test_context_not_supported
    ctx = SSL::SSLContext.new
    ctx.cert = nil
    ctx.cert_store = nil
    return unless RUBY_ENGINE == "mruby"
    assert_raise(NotImplementedError) { ctx.cert = "x" }
    assert_raise(NotImplementedError) { ctx.key = "x" }
    assert_raise(NotImplementedError) { ctx.cert_store = "x" }
    assert_raise(NotImplementedError) { ctx.verify_callback = "x" }
  end

  def test_no_copy
    assert_raise(NoMethodError) { SSL::SSLContext.new.dup }
    assert_raise(NoMethodError) { SSL::SSLContext.new.clone }
  end

  def test_uninitialized
    c = Class.new(SSL::SSLContext) { def initialize; end }
    return unless RUBY_ENGINE == "mruby"
    assert_raise(TypeError) { c.new.verify_mode }
    assert_raise(TypeError) { c.new.options = 0 }
  end

  def test_read_and_write
    return unless openssl?
    serve
    ssl = connect
    ssl.puts "hello"
    assert_equal "olleh\n", ssl.gets
    ssl.write "abc", "def\n"
    assert_equal "fed", ssl.read(3)
    assert_equal "cba\n", ssl.readpartial(100)
    ssl.print "x\nyz\n"
    assert_equal "x", ssl.gets(chomp: true)
    assert_equal "zy\n", ssl.readline
  end

  # more than a record holds, each way
  def test_long_line
    return unless openssl?
    serve
    ssl = connect
    ssl.write("ab" * 7000 + "\n")
    assert_equal "ba" * 7000 + "\n", ssl.gets
  end

  # An SSLSocket that has str to read. After that the connection is at its
  # end, or, with open, a read fails the test: it would wait for the peer.
  def holding(str, open: false)
    ssl = SSL::SSLSocket.new(tcp, verifying)
    @socks << ssl
    if open
      def ssl.sysread(*) = raise("waits for the peer")
    else
      def ssl.sysread(*) = raise(EOFError, "end of file reached")
    end
    ssl.ungetc(str)
    ssl
  end

  # the limit is there, so there is nothing to wait for
  def test_gets_limit_does_not_wait
    return unless RUBY_ENGINE == "mruby"
    return unless openssl?
    serve
    ssl = holding("abcdefgh", open: true)
    assert_equal "ab", ssl.gets("\n", 2)
    assert_equal "cd", ssl.gets(2)
    assert_equal "ef", ssl.gets(nil, 2)
    assert_equal "", ssl.gets(0)
    assert_equal "gh", ssl.readline(2)
  end

  def test_gets_limit
    return unless RUBY_ENGINE == "mruby"
    return unless openssl?
    serve
    ssl = holding("ab\ncd\r\nef\r")
    assert_equal "ab\n", ssl.gets(100)
    assert_equal "cd\r", ssl.gets(3, chomp: true)
    assert_equal "", ssl.gets(3, chomp: true)
    assert_equal "ef\r", ssl.gets(-1, chomp: true)
    assert_equal "", ssl.gets(0)
    assert_nil ssl.gets(1)
    ssl = holding("abcdXYZefg")
    assert_equal "abcdX", ssl.gets("XYZ", 5)
    assert_equal "YZefg", ssl.gets("XYZ", 5)
  end

  def test_lines_limit
    return unless RUBY_ENGINE == "mruby"
    return unless openssl?
    serve
    assert_equal ["abc", "d\n", "ef"], holding("abcd\nef").readlines(3)
    assert_equal ["a", "\n", "b"], holding("a\nb").readlines("\n", 1)
    assert_equal ["a", "b"], holding("a\nb\n").readlines(chomp: true)
    lines = []
    ssl = holding("abcd\nef")
    assert_true ssl.equal?(ssl.each(3) { |line| lines << line })
    assert_equal ["abc", "d\n", "ef"], lines
    assert_equal "ab", holding("ab\n").readline("\n", 5, chomp: true)
    assert_raise(ArgumentError) { holding("a").each_line(0) { } }
    assert_raise(ArgumentError) { holding("a").readlines(0) }
  end

  # what is encrypted is the connection given, not one of its own
  def test_uses_the_socket_given
    return unless openssl?
    serve
    sock = tcp
    port = sock.addr[1]
    ssl = SSL::SSLSocket.new(sock, verifying)
    ssl.hostname = "localhost"
    ssl.connect
    assert_true ssl.to_io.equal?(sock)
    assert_true ssl.io.equal?(sock)
    assert_false sock.closed?
    assert_equal port, ssl.addr[1]
    assert_equal sock.fileno, ssl.fileno
    ssl.close
    # sync_close is off, so the socket stays open
    assert_false sock.closed?
  end

  def test_sync_close
    return unless openssl?
    serve
    ssl = connect
    assert_true ssl.sync_close
    ssl.close
    assert_true ssl.to_io.closed?
    assert_true ssl.closed?
    assert_nil ssl.close
    assert_true message(StandardError) { ssl.sysread(1) }.is_a?(String)
  end

  def test_connection_info
    return unless openssl?
    serve
    ssl = connect
    assert_equal "localhost", ssl.hostname
    assert_equal "TLSv1.3", ssl.ssl_version
    assert_equal 4, ssl.cipher.size
    assert_equal 0, ssl.verify_result
    assert_equal 0, ssl.pending
    assert_equal false, ssl.session_reused?
  end

  def test_max_version
    return unless openssl?
    serve
    # one at a time, as the server takes them
    [:TLS1_2, SSL::TLS1_2_VERSION].each do |v|
      ssl = connect(verifying(max_version: v))
      assert_equal "TLSv1.2", ssl.ssl_version
      ssl.close
    end
  end

  def test_unknown_authority
    return unless openssl?
    serve
    ctx = SSL::SSLContext.new
    ctx.set_params
    m = message(SSL::SSLError) { connect(ctx) }
    assert_true m.include?("certificate verify failed (self-signed certificate)") || m.include?("certificate verify failed (self signed certificate)")
  end

  def test_wrong_hostname
    return unless openssl?
    serve
    m = message(SSL::SSLError) { connect(verifying, "example.com") }
    assert_true m.include?("certificate verify failed (hostname mismatch)")
    # not asked to look at the name
    ssl = connect(verifying(verify_hostname: false), "example.com")
    assert_raise(SSL::SSLError) { ssl.post_connection_check("example.com") }
    assert_equal true, ssl.post_connection_check("localhost")
    assert_equal true, ssl.post_connection_check("127.0.0.1")
    assert_raise(SSL::SSLError) { ssl.post_connection_check("127.0.0.2") }
  end

  # the last name counts, for SNI and for the verification
  def test_hostname_set_again
    return unless openssl?
    serve
    ssl = SSL::SSLSocket.new(tcp, verifying)
    ssl.sync_close = true
    ssl.hostname = "127.0.0.2"
    ssl.hostname = "example.com"
    ssl.hostname = "localhost"
    ssl.connect
    assert_equal "localhost", ssl.hostname
    ssl.close
  end

  # CRuby asks for the address as a name, and this server refuses that
  def test_no_sni_for_an_address
    return unless RUBY_ENGINE == "mruby"
    return unless openssl?
    # this server ends the handshake for the name "localhost" alone
    serve("-rev -servername localhost -servername_fatal -cert2 #{cert} -key2 #{DIR}/key.pem")
    ssl = SSL::SSLSocket.new(tcp, verifying)
    ssl.sync_close = true
    ssl.hostname = "example.com"
    ssl.hostname = "127.0.0.1"
    ssl.connect
    ssl.puts "ok"
    assert_equal "ko\n", ssl.gets
    ssl.close
  end

  def test_bad_arguments_leave_the_buffer
    return unless RUBY_ENGINE == "mruby"
    return unless openssl?
    serve
    ssl = connect
    ssl.ungetc("abc")
    assert_raise(ArgumentError) { ssl.read(-1) }
    assert_raise(ArgumentError) { ssl.readpartial(-1) }
    assert_raise(ArgumentError) { ssl.read_nonblock(-1) }
    assert_raise(ArgumentError) { ssl.gets("") }
    assert_raise(TypeError) { ssl.gets(1, 2) }
    assert_equal "abc", ssl.read(3)
  end

  # Writes str again and again in a task, until it is told to stop, and ends
  # with a line "end". The String is small, as the heap of the VM can be; it
  # is their number that fills the buffers of the sockets. An error ends the
  # server too, so that who reads sees the end of the data and does not wait.
  class Writer
    attr_reader :count, :written, :error

    def initialize(ssl, str, &on_error)
      @count = 0
      @written = 0
      @stop = false
      writer = self # self is another object in the block of a task
      Task.new { writer.run(ssl, str, on_error) }
    end

    def run(ssl, str, on_error)
      until @stop
        @written += ssl.write(str)
        @count += 1
      end
      ssl.write("end\n")
    rescue Exception => e
      @error = "#{e.class}: #{e.message}"
      on_error.call
    end

    # until a write does not come back, as the server is stopped
    def wait_until_blocked
      seen = -1
      while seen != @count
        seen = @count
        sleep 0.3
      end
      raise @error if @error
    end

    def stop
      @stop = true
    end
  end

  # what the server sends back until both the line "end" and all of the
  # others are there, as line => how many times. The server is ended after a
  # minute, so that a line that never comes is an error and not a wait.
  def tally(ssl, pid, *others)
    lines = {}
    done = false
    Task.new do
      i = 0
      until done || i == 600
        sleep 0.1
        i += 1
      end
      IO.popen("kill -KILL #{pid}; true") { |io| io.read } unless done
    end
    until lines["dne\n"] && others.all? { |o| lines[o] }
      line = ssl.gets
      break if line.nil?
      lines[line] = (lines[line] || 0) + 1
    end
    lines
  ensure
    done = true
  end

  # While one task waits in a write, another starts a write of its own.
  # Neither may go into the other's record.
  def test_writes_of_two_tasks
    return unless openssl?
    return unless RUBY_ENGINE == "mruby"
    serve
    ssl = connect
    pid = @server.pid
    sh("kill -STOP #{pid}; true")
    line = "a" * 1000 + "\n"
    writer = Writer.new(ssl, line * 50) { sh("kill -KILL #{pid}; true") }
    writer.wait_until_blocked
    Task.new { ssl.write("b\n") }
    sleep 0.1
    assert_equal :wait_writable, ssl.write_nonblock("c\n", exception: false)
    writer.stop
    sh("kill -CONT #{pid}; true")
    lines = tally(ssl, pid, "b\n")
    assert_nil writer.error
    assert_equal [writer.count * 50, 1, 1], [lines[line], lines["b\n"], lines["dne\n"]]
    assert_equal 3, lines.size
  end

  # another task empties the buffer while gets waits for the rest of a line
  def test_gets_and_read_of_two_tasks
    return unless openssl?
    return unless RUBY_ENGINE == "mruby"
    serve
    ssl = connect
    ssl.ungetc("abc")
    line = nil
    Task.new { line = ssl.gets }
    sleep 0.1
    assert_equal "abc", ssl.read(3)
    ssl.write("x\n")
    i = 0
    while line.nil? && i < 50
      sleep 0.1
      i += 1
    end
    assert_equal "x\n", line
  end

  # what is written is the String as it was when write was called
  def test_string_changed_during_a_write
    return unless openssl?
    return unless RUBY_ENGINE == "mruby"
    serve
    ssl = connect
    pid = @server.pid
    sh("kill -STOP #{pid}; true")
    line = "a" * 1000 + "\n"
    str = line * 50
    writer = Writer.new(ssl, str) { sh("kill -KILL #{pid}; true") }
    writer.wait_until_blocked
    str.replace("x\n")
    writer.stop
    sh("kill -CONT #{pid}; true")
    lines = tally(ssl, pid)
    assert_nil writer.error
    assert_equal [writer.count * 50, 1], [lines[line], lines["dne\n"]]
    assert_equal 2, lines.size
    assert_equal writer.count * 50 * line.bytesize, writer.written
  end

  def test_no_verification
    return unless openssl?
    serve
    ssl = connect(SSL::SSLContext.new, "example.com")
    ssl.puts "ok"
    assert_equal "ko\n", ssl.gets
  end

  def test_nonblock
    return unless openssl?
    serve
    ssl = SSL::SSLSocket.new(tcp, verifying)
    ssl.sync_close = true
    ssl.hostname = "localhost"
    @socks << ssl
    waits = 0
    while true
      r = ssl.connect_nonblock(exception: false)
      break unless r.is_a?(Symbol)
      waits += 1
      r == :wait_readable ? ssl.to_io.wait_readable(5) : ssl.to_io.wait_writable(5)
    end
    assert_true r.equal?(ssl)
    assert_true 0 < waits
    # TLS 1.3 sends its session tickets after the handshake; they are no data
    r = ssl.read_nonblock(10, exception: false)
    assert_equal :wait_readable, r
    assert_raise(SSL::SSLErrorWaitReadable) { ssl.read_nonblock(10) }
    assert_equal 3, ssl.write_nonblock("ab\n")
    ssl.to_io.wait_readable(5)
    assert_equal "ba\n", ssl.readpartial(10)
  end

  def test_end_of_file
    return unless openssl?
    serve("-www")
    ssl = connect
    ssl.write "GET / HTTP/1.0\r\n\r\n"
    head = ssl.gets
    assert_equal "HTTP/1.0 200 ok\r\n", head
    body = ssl.read
    assert_true body.include?("s_server")
    assert_true ssl.eof?
    assert_nil ssl.gets
    assert_equal "", ssl.read
    assert_nil ssl.read(1)
    assert_raise(EOFError) { ssl.readpartial(1) }
    assert_raise(EOFError) { ssl.readline }
  end

  # an error and not a signal that ends the process
  def test_write_to_a_closed_peer
    return unless openssl?
    serve
    ssl = connect
    sh("kill -9 #{@server.pid}; true")
    raised = false
    i = 0
    begin
      while i < 50
        ssl.write "x" * 1000 + "\n"
        sleep 0.01
        i += 1
      end
    rescue SystemCallError, SSL::SSLError
      raised = true
    end
    assert_true raised
  end

  def test_not_tls
    server = TCPServer.new("127.0.0.1", PORT + 1)
    sock = TCPSocket.new("127.0.0.1", PORT + 1)
    @socks << sock
    peer = server.accept
    @socks << peer
    peer.write "220 this is no TLS server, but it says something\r\n"
    ssl = SSL::SSLSocket.new(sock, SSL::SSLContext.new)
    assert_raise(SSL::SSLError) { ssl.connect }
    server.close
  end

  def test_before_the_handshake
    server = TCPServer.new("127.0.0.1", PORT + 2)
    sock = TCPSocket.new("127.0.0.1", PORT + 2)
    @socks << sock
    ssl = SSL::SSLSocket.new(sock)
    assert_raise(TypeError) { SSL::SSLSocket.new(sock, 1) }
    assert_raise(TypeError) { SSL::SSLSocket.new("socket") }
    # nothing was sent, so there is nothing to end
    ssl.close
    server.close
  end
end
