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

  # The peer as getpeername(2) says: an IP address, not the name given to
  # connect
  def remote_address
    name = BasicSocket.__peername(fileno)
    __addrinfo(name[0], name[1])
  end

  # This end: [address_family, port, hostname, numeric_address]
  def addr
    name = BasicSocket.__sockname(fileno)
    host = name[0]
    ["AF_INET", name[1], host, host]
  end

  def local_address
    name = BasicSocket.__sockname(fileno)
    __addrinfo(name[0], name[1])
  end

  # A TCP address; UDPSocket gives a UDP one
  private def __addrinfo(host, port)
    Addrinfo.tcp(host, port)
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

  @@do_not_reverse_lookup = true

  # What Socket.getaddrinfo does when it is not told: false makes it look
  # up the name of an address
  def self.do_not_reverse_lookup
    @@do_not_reverse_lookup
  end

  def self.do_not_reverse_lookup=(value)
    @@do_not_reverse_lookup = value ? true : false
  end

  # Kept for the callers that set it (servers do); peeraddr here never
  # looks a name up, so it changes nothing
  def do_not_reverse_lookup
    value = @do_not_reverse_lookup
    value.nil? ? @@do_not_reverse_lookup : value
  end

  def do_not_reverse_lookup=(value)
    @do_not_reverse_lookup = value ? true : false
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

  # self at once when the buffer holds bytes, without a select: a peer that
  # sent two requests together has the second in the buffer already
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
