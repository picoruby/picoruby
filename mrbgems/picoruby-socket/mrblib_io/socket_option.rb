# Socket options (setsockopt(2), getsockopt(2)) of the sockets that are IO
# objects. A level and an option are an Integer or a name, with or without
# its prefix: :SOCKET or "SOL_SOCKET", :KEEPALIVE or "SO_KEEPALIVE".
class Socket
  class Option
    attr_reader :family, :level, :optname, :data
    alias to_s data

    def self.int(family, level, optname, value)
      new(family, level, optname, BasicSocket.__int_bytes(value))
    end

    def self.bool(family, level, optname, value)
      int(family, level, optname, value ? 1 : 0)
    end

    # data: the bytes of the value, as the system has them
    def initialize(family, level, optname, data)
      @family = Option.__family(family)
      @level = Option.__level(level)
      @optname = Option.__optname(@level, optname)
      @data = data
    end

    def int
      BasicSocket.__bytes_int(@data)
    end

    # Some options are one byte
    def bool
      data = @data
      return data.getbyte(0) != 0 if data.bytesize == 1
      int != 0
    end

    def unpack(template)
      @data.unpack(template)
    end

    def self.__family(name)
      return name if name.is_a?(Integer)
      s = name.to_s
      __constant(s, "AF_") || __constant(s, "PF_") ||
        raise(SocketError, "unknown socket domain: #{name}")
    end

    def self.__socktype(name)
      return name if name.is_a?(Integer)
      __constant(name.to_s, "SOCK_") || raise(SocketError, "unknown socket type: #{name}")
    end

    def self.__level(name)
      return name if name.is_a?(Integer)
      s = name.to_s
      __constant(s, "SOL_") || __constant(s, "IPPROTO_") ||
        raise(SocketError, "unknown protocol level: #{name}")
    end

    def self.__optname(level, name)
      return name if name.is_a?(Integer)
      prefix = case level
               when Socket::SOL_SOCKET then "SO_"
               when Socket::IPPROTO_TCP then "TCP_"
               when Socket::IPPROTO_IP then "IP_"
               end
      (prefix && __constant(name.to_s, prefix)) ||
        raise(SocketError, "unknown socket level option name: #{name}")
    end

    # The value of the constant called name, or prefix and name; nil when
    # there is none
    def self.__constant(name, prefix)
      name = prefix + name unless name.start_with?(prefix)
      constants = Socket::Constants
      constants.const_defined?(name) ? constants.const_get(name) : nil
    rescue NameError   # no name of a constant at all
      nil
    end
  end
end

class BasicSocket
  # setsockopt(level, optname, optval) or setsockopt(option) -> 0. optval is
  # an Integer, true, false, or a String of the value's bytes.
  def setsockopt(level, *rest)
    fd = fileno
    if rest.empty? && level.is_a?(Socket::Option)
      option = level
      return BasicSocket.__setsockopt(fd, option.level, option.optname, option.data)
    end
    unless rest.size == 2
      raise ArgumentError, "wrong number of arguments (given #{rest.size + 1}, expected 3)"
    end
    optname = rest[0] #: Socket::sockopt_name
    optval = rest[1] #: Socket::optval
    name = level #: Socket::sockopt_name
    level = Socket::Option.__level(name)
    BasicSocket.__setsockopt(fd, level, Socket::Option.__optname(level, optname), optval)
  end

  # The option's value as a Socket::Option
  def getsockopt(level, optname)
    fd = fileno
    level = Socket::Option.__level(level)
    optname = Socket::Option.__optname(level, optname)
    data = BasicSocket.__getsockopt(fd, level, optname)
    Socket::Option.new(BasicSocket.__address_family(fd), level, optname, data)
  end
end
