class SocketError < StandardError; end

class EOFError < IOError; end

class BasicSocket
  CONNECTION_TIMEOUT_MS = 10_000
  READ_TIMEOUT_MS = 60_000

  private def __connection_timeout_ms
    CONNECTION_TIMEOUT_MS
  end

  # A connection that timed out cannot be used, so release its resources here.
  private def __wait_for_event(event_queue, timeout_message)
    unless event_queue.pop(timeout_ms: __connection_timeout_ms)
      close
      raise SocketError, timeout_message
    end
  end

  # A read timeout is recoverable (the peer may just be slow), so keep the
  # socket open and let the caller retry or close.
  private def __readpartial_event_queue(maxlen, timeout_message)
    event_queue = @event_queue
    return __readpartial_poll(maxlen) unless event_queue

    data = read_nonblock(maxlen)
    while data.nil?
      unless event_queue.pop(timeout_ms: READ_TIMEOUT_MS)
        raise SocketError, timeout_message
      end
      data = read_nonblock(maxlen)
    end
    # @type var data: String
    data
  end

  # Blocking waits (TCPServer#accept, UDPSocket#recvfrom) share this loop.
  # The block is the non-blocking probe and returns nil while nothing is
  # ready.
  #
  # Ctrl-C: the shell dispatches SIGINT from its own task and then stops the
  # task blocked here without unwinding it, so the trap handler runs on a
  # different stack and nothing in this frame (locals, ensure) can be relied
  # on to run afterwards. The handler therefore touches only the socket
  # object: it marks it, puts the previous handler back, and closes it
  # (which also wakes the event queue). This side then finds the socket
  # closed and raises Interrupt.
  #
  # A close from another task (e.g. DRb.stop_service) is reported as IOError,
  # like CRuby does for a stream closed in another thread.
  private def __wait_interruptible
    __raise_closed if closed?
    owner = __install_int_handler
    begin
      while !closed?
        result = yield
        return result if result
        # a SIGINT the process caught runs its handler here (ours closes
        # this socket); see Signal.__dispatch_pending
        Signal.__dispatch_pending
        if event_queue = @event_queue
          event_queue.pop
        elsif is_a?(IO)
          # until readable, but 100 ms at most, so that a caught SIGINT
          # still gets dispatched above
          wait_readable(0.1)
        else
          sleep_ms 10
        end
      end
    ensure
      __restore_int_handler if owner
    end
    __raise_closed
  end

  private def __raise_closed
    raise Interrupt if @interrupted
    raise IOError, "closed stream"
  end

  # Returns true when this call installed the handler. accept_loop installs
  # it once for its whole lifetime, so that Ctrl-C while the block handles a
  # client still closes the listening socket; the nested accept then leaves
  # it alone.
  private def __install_int_handler
    return false if @int_handler
    handler = __build_int_handler
    @int_handler = handler
    @previous_int_handler = Signal.trap(:INT, handler)
    true
  end

  # The Proc is built in a method of its own so that its environment is
  # detached from the task stack by the time it can run: mruby moves a
  # block's captured variables to the heap when the defining method returns.
  # It captures nothing but self on purpose.
  private def __build_int_handler
    Proc.new { __handle_int_signal }
  end

  private def __handle_int_signal
    @interrupted = true
    __restore_int_handler
    close
  end

  # Put the previous handler back only if ours is still the current one;
  # another task may have installed its own trap in the meantime and that
  # one must survive. Signal.trap is the only way to read the current
  # handler, hence the swap. Identity goes through object_id because
  # mruby/c has no equal?.
  private def __restore_int_handler
    handler = @int_handler
    return unless handler
    @int_handler = nil
    previous = @previous_int_handler
    @previous_int_handler = nil
    # @type var current: untyped
    current = Signal.trap(:INT, previous || "DEFAULT")
    Signal.trap(:INT, current) unless current.object_id == handler.object_id
  end

end

# The IO-like methods written in Ruby over readpartial and send. BasicSocket
# takes them where a socket is not an IO object (the lwIP ports, mruby/c);
# where the sockets are IO (BasicSocket < IO, the POSIX port with mruby-io)
# IO's own methods do this and only SSLSocket, no IO as in CRuby, takes them.
module BasicSocket::IOCompat
  def read(maxlen = nil)
    raise TypeError, "no implicit conversion into Integer" unless maxlen.nil? || maxlen.is_a?(Integer)
    if maxlen.nil?
      res = ''
      begin
        while true
          res << readpartial(100)
        end
      rescue EOFError
      end
      return res
    elsif maxlen < 0
      raise ArgumentError, "negative length #{maxlen} given"
    elsif maxlen == 0
      return ''
    else
      res = ''
      remaining = maxlen
      begin
        while 0 < remaining
          chunk = readpartial(remaining)
          res << chunk
          remaining -= chunk.bytesize
        end
      rescue EOFError
      end
      return res.empty? ? nil : res
    end
  end

  def write(*str_ary)
    write_len = 0
    i = 0
    str_ary_len = str_ary.length
    while i < str_ary_len
      str = str_ary[i].to_s
      offset = 0
      str_len = str.bytesize
      while offset < str_len
        rest = str.byteslice(offset, str_len - offset)
        raise RuntimeError, "write failed" if rest.nil? || rest.empty?
        sent = send(rest, 0)
        raise RuntimeError, "write failed" if sent <= 0
        offset += sent
        write_len += sent
      end
      i += 1
    end
    write_len
  end

  def puts(*args)
    if args.length == 0
      write("\n")
      return nil
    end
    i = 0
    args_len = args.length
    while i < args_len
      arg_str = args[i]&.to_s
      write(arg_str) if arg_str
      write("\n") unless arg_str&.end_with?("\n")
      i += 1
    end
    nil
  end

  def gets(sep = "\n")
    buffer = ""
    begin
      while true
        buffer << readpartial(1)
        break if buffer.end_with?(sep)
      end
    rescue EOFError
      return nil if buffer.empty?
    end
    buffer
  end

  def print(*args)
    i = 0
    args_len = args.length
    while i < args_len
      write(args[i].to_s)
      i += 1
    end
    nil
  end

  def eof?
    closed?
  end

  def peeraddr
    # Returns [address_family, port, hostname, numeric_address]
    ["AF_INET", remote_port, remote_host, remote_host]
  end

  def remote_address
    # Returns simplified Addrinfo
    "#{remote_host}:#{remote_port}"
  end

  def local_address
    # Not implemented yet
    nil
  end
end

if Object.const_defined?(:IO) && BasicSocket.ancestors.include?(IO)
  # Sockets are IO objects: the stream, read, write, gets, eof?, close and
  # fileno are IO's. Here is what a socket has besides, over the class
  # methods of socket_io.c, which take the descriptor.
  class BasicSocket
    # The peer, as connect or accept recorded it, else as the socket says
    def remote_host
      @remote_host ||= BasicSocket.__peername(fileno)[0]
    end

    def remote_port
      @remote_port ||= BasicSocket.__peername(fileno)[1]
    end

    def peeraddr
      host = remote_host
      ["AF_INET", remote_port, host, host]
    end

    def remote_address
      "#{remote_host}:#{remote_port}"
    end

    # This end: [address_family, port, hostname, numeric_address]
    def addr
      name = BasicSocket.__sockname(fileno)
      host = name[0]
      ["AF_INET", name[1], host, host]
    end

    # No Addrinfo here
    def local_address
      nil
    end

    def send(data, flags = 0)
      write(data)
    end

    # Bytes are waiting to be read
    def ready?
      BasicSocket.__ready?(fileno)
    end

    # IO's, with the gem's answer for nothing pending: nil for the bare
    # call (what the net gems poll on), :wait_readable with exception:
    # false, as CRuby answers. The end of the stream is EOFError, or nil
    # with exception: false.
    def read_nonblock(maxlen, buf = nil, exception: true)
      r = super(maxlen, buf, exception: false)
      return r unless exception
      raise EOFError, "end of file reached" if r.nil?
      r == :wait_readable ? nil : r
    end

    # End one or both directions of the connection, as shutdown(2); a
    # socket with no connection raises Errno::ENOTCONN (CRuby too)
    def shutdown(how = Socket::SHUT_RDWR)
      BasicSocket.__shutdown(fileno, how)
    end

    # Kept for the callers that set it (servers do); peeraddr here never
    # looks a name up, so it changes nothing
    def do_not_reverse_lookup
      @do_not_reverse_lookup
    end

    def do_not_reverse_lookup=(value)
      @do_not_reverse_lookup = value
    end

    # Reads and writes that wait on the caller's task. IO's own wait in
    # read(2) and write(2), and a wait in C holds every task: one peer that
    # stops halfway through a line, or reads nothing, would stop the whole
    # VM. These fill the read buffer without waiting (__rbuf_fill, C) until
    # IO's method can finish from what the buffer holds, and wait between
    # fills with wait_readable; a write goes out in write_nonblock pieces
    # with wait_writable between them. The buffer stays IO's, so getc,
    # ungetc and the others see the bytes in order. Where the task cannot
    # give the CPU away (a block called from C) the waits are sleeps that
    # hold the other tasks, as a read in C did.

    # self at once when the buffer holds bytes: IO.select sees only the
    # descriptor, and a peer that sent two requests together has the second
    # in the buffer already
    def wait_readable(timeout = nil)
      return self if 0 < __rbuf_size
      super ? self : nil
    end

    def ready?
      0 < __rbuf_size || BasicSocket.__ready?(fileno)
    end

    def gets(*args)
      # the separator and limit as IO#gets reads its arguments: a lone
      # non-String is a limit with no separator, nil is no separator, ""
      # is the paragraph separator
      sep = "\n" #: String?
      limit = nil #: Integer?
      if 0 < args.size
        rs = args[0]
        if 1 < args.size
          limit = args[1]
        elsif !rs.nil? && !rs.is_a?(String)
          limit = rs
          rs = nil
        end
        sep = rs.nil? ? nil : (rs.empty? ? "\n\n" : rs)
      end
      line = nil #: String?
      while true
        n = __rbuf_size
        if 0 < n
          if (sep && 0 <= __rbuf_index(sep)) || (limit && limit <= n)
            # steep cannot pick IO#gets's overload for a splat
            return __rbuf_join(line, super(*__gets_args(args, limit))) # steep:ignore UnresolvedOverloading
          end
        end
        r = __rbuf_fill
        if r == 0
          # the end: IO's gets takes the rest without waiting
          return __rbuf_join(line, super(*__gets_args(args, limit))) # steep:ignore UnresolvedOverloading
        elsif r.nil?
          wait_readable
        elsif r == false
          return super(*__gets_args(args, limit)) if n == 0 # steep:ignore UnresolvedOverloading
          # the buffer is full and holds no separator: the line goes on.
          # The last bytes stay, in case a separator starts there.
          take = n - (sep ? sep.bytesize - 1 : 0)
          chunk = readpartial(take)
          line = line ? line << chunk : chunk
          limit -= take if limit
        end
      end
    end

    def readline(*args)
      line = gets(*args)
      raise EOFError, "end of file reached" if line.nil?
      line
    end

    def readlines(*args)
      lines = [] #: Array[String]
      while (line = gets(*args))
        lines << line
      end
      lines
    end

    def readpartial(maxlen, outbuf = nil)
      __rbuf_wait if 0 < maxlen
      outbuf ? super(maxlen, outbuf) : super(maxlen)
    end

    def read(length = nil, outbuf = nil)
      return outbuf ? super(0, outbuf) : super(0) if length == 0
      acc = nil #: String?
      while true
        n = __rbuf_size
        break if length && length <= n
        r = __rbuf_fill
        break if r == 0
        if r.nil?
          wait_readable
        elsif r == false
          break if n == 0   # no buffer: IO's own
          # full: take what is there and read on
          chunk = readpartial(n)
          acc = acc ? acc << chunk : chunk
          length -= n if length
        end
      end
      rest = length ? super(length) : super()
      result = __rbuf_join(acc, rest)
      if outbuf
        outbuf.replace(result || "")
        return result ? outbuf : nil
      end
      result
    end

    def getc
      __rbuf_wait
      super
    end

    def getbyte
      __rbuf_wait
      super
    end

    def readchar
      __rbuf_wait
      super
    end

    def readbyte
      __rbuf_wait
      super
    end

    def eof?
      __rbuf_wait
      super
    end
    alias eof eof?

    def write(*objs)
      total = 0
      i = 0
      count = objs.size
      while i < count
        str = objs[i].to_s
        size = str.bytesize
        off = 0
        while off < size
          r = write_nonblock(off == 0 ? str : str.byteslice(off, size - off).to_s, exception: false)
          if r.is_a?(Integer)
            off += r
          else
            wait_writable   # :wait_writable
          end
        end
        total += size
        i += 1
      end
      total
    end

    def <<(obj)
      write(obj)
      self
    end

    def print(*objs)
      write(*objs)
      nil
    end

    def puts(*objs)
      out = ""
      if objs.empty?
        out << "\n"
      else
        __puts_lines(objs, out)
      end
      write(out)
      nil
    end

    def putc(c)
      write(c.is_a?(Integer) ? (c & 0xff).chr : c.to_s[0].to_s)
      c
    end

    # Wait until the buffer holds a byte or the peer has closed
    private def __rbuf_wait
      while __rbuf_size == 0
        r = __rbuf_fill
        return if r == 0 || r == false
        wait_readable if r.nil?
      end
    end

    # The arguments for IO#gets once `limit` bytes of the line are left
    private def __gets_args(args, limit)
      return args if limit.nil?
      args.size < 2 ? [limit] : [args[0], limit]
    end

    private def __rbuf_join(head, tail)
      return tail if head.nil?
      head << tail if tail
      head
    end

    # puts's lines for objs into out: an Array is its elements, each line
    # ends in a newline
    private def __puts_lines(objs, out)
      i = 0
      count = objs.size
      while i < count
        obj = objs[i]
        if obj.is_a?(Array)
          if obj.empty?
            out << "\n"
          else
            __puts_lines(obj, out)
          end
        else
          s = obj.to_s
          out << s
          out << "\n" unless s.end_with?("\n")
        end
        i += 1
      end
    end
  end
else
  BasicSocket.include(BasicSocket::IOCompat)
end
