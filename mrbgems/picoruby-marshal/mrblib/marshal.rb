require 'pack'

module Marshal
  MAJOR_VERSION = 4
  MINOR_VERSION = 8
  VERSION_STRING = "\x04\x08"

  TYPE_NIL       = '0'
  TYPE_TRUE      = 'T'
  TYPE_FALSE     = 'F'
  TYPE_FIXNUM    = 'i'
  TYPE_BIGNUM    = 'l'
  TYPE_FLOAT     = 'f'
  TYPE_STRING    = '"'
  TYPE_SYMBOL    = ':'
  TYPE_SYMLINK   = ';'
  TYPE_LINK      = '@'
  TYPE_ARRAY     = '['
  TYPE_HASH      = '{'
  TYPE_IVAR      = 'I'
  TYPE_OBJECT    = 'o'
  TYPE_USERDEF   = 'u'
  TYPE_USRMARSHAL = 'U'
  TYPE_CLASS     = 'c'
  TYPE_MODULE    = 'm'

  # Built-in classes that keep their state outside instance variables: as
  # an 'o' record they would load back empty, so dump raises instead
  NO_IVAR_STATE = %w[Range Struct Data Method UnboundMethod Rational Complex Random]

  # An Integer within 30 bits is an 'i' record, as in CRuby; one beyond
  # them an 'l' record (CRuby's Bignum), whatever width this VM's are
  FIXNUM_MIN = -(1 << 30)
  FIXNUM_MAX = (1 << 30) - 1
  # In place of the number of an object that has none yet: a Time, which a
  # loader numbers after its instance variables
  BEING_DUMPED = -1
  # The bytes of this VM's Integer: 8, or 4 on an mruby/c built with
  # 32-bit integers, where adding past 2**31 wraps or raises
  INT_BYTES = begin
    (2147483647 + 1) > 0 ? 8 : 4
  rescue RangeError
    4
  end

  # What load reads of an IO, by the position from where it began, as from a
  # String. It is what load reads of a String too when it has a proc or
  # freeze:, for it carries them.
  class Source
    attr_reader :proc
    # The number of the object that _load made last
    attr_accessor :made

    def initialize(io, bytes = "")
      @io = io
      @bytes = bytes
      @proc = nil
      @freeze = false
      @done = {}
      @made = 0
    end

    def hook(proc, freeze)
      @proc = proc
      # mruby/c has no freeze
      @freeze = freeze && @bytes.respond_to?(:freeze) ? true : false
    end

    def hooked?
      @proc || @freeze ? true : false
    end

    def freeze?
      @freeze
    end

    # The numbers of the objects that are read to their end
    def done(number)
      @done[number] = true
    end

    def done?(number)
      @done[number] ? true : false
    end

    def fill(size)
      raise ArgumentError, "marshal data too short" if @io.nil? && @bytes.bytesize < size
      while @bytes.bytesize < size
        bytes = @io.read(size - @bytes.bytesize)
        raise EOFError, "end of file reached" if bytes.nil? || bytes.empty?
        @bytes << bytes
      end
    end

    def getbyte(pos)
      @bytes.getbyte(pos)
    end

    def byteslice(pos, len)
      @bytes.byteslice(pos, len)
    end
  end

  class << self
    # The bytes of obj, or io with them written to it. CRuby's limit on the
    # depth is not taken.
    def dump(obj, io = nil) # steep:ignore MethodArityMismatch
      out = io #: untyped
      raise TypeError, "instance of IO needed" unless out.nil? || out.respond_to?(:write)
      # bytes, whatever the strings in it are
      result = tag_encoding(VERSION_STRING.dup, "ASCII-8BIT")
      # objs is what this dump wrote, in the order a loader numbers the
      # objects it reads. ids is the number of each that a link ('@') can
      # refer to, by its object_id. Each dump has its own, as tasks can
      # switch in the middle of one.
      objs = [] #: Array[untyped]
      ids = {} #: Hash[Integer, Integer]
      result << dump_object(obj, objs, ids)
      return result if out.nil?
      out.binmode if out.respond_to?(:binmode)
      out.write(result)
      out
    end

    # Do not load data from an untrusted source: the data names the classes
    # to allocate and the instance variables to set, and calls their
    # marshal_load or _load, as in CRuby. data is a String, or an IO, of
    # which one object is read and no byte after it.
    #
    # proc is called with each object, what is in it first, and what it
    # returns takes the place of the object. freeze: true freezes all of them
    # but classes and modules, before proc has them; it has no effect on
    # mruby/c, which cannot freeze an object.
    def load(data, proc = nil, opts = nil) # steep:ignore MethodArityMismatch
      # @type var data: untyped
      # @type var proc: untyped
      if opts.nil? && proc.is_a?(Hash)
        opts = proc
        proc = nil
      end
      freeze = opts && opts[:freeze] ? true : false
      unless data.is_a?(String)
        unless data.respond_to?(:getbyte) && data.respond_to?(:read)
          raise TypeError, "instance of IO needed"
        end
        data.binmode if data.respond_to?(:binmode)
        data = Source.new(data)
      end
      if proc || freeze
        data = Source.new(nil, data) if data.is_a?(String)
        data.hook(proc, freeze)
      end
      need(data, 2)

      major = data.getbyte(0) || 0
      minor = data.getbyte(1) || 0

      if major != MAJOR_VERSION || minor != MINOR_VERSION
        raise TypeError, "incompatible marshal file format (can't be read)\n\tformat version #{major}.#{minor} required; #{MAJOR_VERSION}.#{MINOR_VERSION} given"
      end

      pos = 2
      # the symbols read so far, for ';' to refer to
      symbols = [] #: Array[Symbol]
      # the objects, for '@': all but nil, true, false, symbols and the
      # Integers of an 'i' record
      objects = [] #: Array[untyped]
      hooked = hooked?(data)
      obj, pos = hooked ? load_value(data, pos, symbols, objects) : load_object(data, pos, symbols, objects)
      obj
    end

    private

    def dump_object(obj, objs, ids)
      case obj
      when NilClass
        TYPE_NIL
      when TrueClass
        TYPE_TRUE
      when FalseClass
        TYPE_FALSE
      when Integer
        # @type var obj: Integer
        dump_integer(obj, objs)
      when Float
        # @type var obj: Float
        objs << obj
        dump_float(obj)
      when String
        # @type var obj: String
        link = dump_link(obj, ids)
        return link if link
        register(obj, objs, ids)
        dump_string(obj)
      when Symbol
        # @type var obj: Symbol
        dump_symbol(obj)
      when Array
        dump_array(obj, objs, ids)
      when Hash
        dump_hash(obj, objs, ids)
      else
        dump_other(obj, objs, ids)
      end
    end

    # Classes, modules and other objects, on the mruby VM. mruby/c has no
    # Class or Module to tell them by, nor Exception#backtrace.
    def dump_other(obj, objs, ids)
      raise ArgumentError, "can't dump #{obj.class}" unless Object.const_defined?(:Module)
      if obj.is_a?(Class)
        objs << obj
        TYPE_CLASS + dump_bytes(class_path(obj))
      elsif obj.is_a?(Module)
        objs << obj
        TYPE_MODULE + dump_bytes(class_path(obj))
      elsif obj.is_a?(Proc)
        raise TypeError, "no _dump_data is defined for class #{obj.class}"
      else
        link = dump_link(obj, ids)
        return link if link
        if obj.respond_to?(:marshal_dump)
          register(obj, objs, ids)
          TYPE_USRMARSHAL + dump_symbol(class_path(obj.class).to_sym) + dump_object(obj.marshal_dump, objs, ids)
        elsif obj.respond_to?(:_dump)
          str = obj._dump(-1)
          record = with_encoding(str, TYPE_USERDEF + dump_symbol(class_path(obj.class).to_sym) + dump_bytes(str))
          # a loader numbers what _load makes after its instance variables
          register(obj, objs, ids)
          record
        elsif Object.const_defined?(:Time) && obj.is_a?(Time)
          # as above, so one of its instance variables cannot link to it
          ids[obj.object_id] = BEING_DUMPED
          record = dump_time(obj, objs, ids)
          register(obj, objs, ids)
          record
        elsif no_ivar_state?(obj)
          raise TypeError, "can't dump #{obj.class}"
        else
          register(obj, objs, ids)
          dump_plain_object(obj, objs, ids)
        end
      end
    end

    # obj gets the next number, before what is in it is written
    def register(obj, objs, ids)
      ids[obj.object_id] = objs.size
      objs << obj
    end

    # '@' and the number of obj, when this dump wrote it already: CRuby
    # writes an object once. Without the link, an Array that is in another
    # twice would be written twice at each level, and one that is in itself
    # without an end.
    def dump_link(obj, ids)
      number = ids[obj.object_id]
      return nil unless number
      if number == BEING_DUMPED
        raise ArgumentError, "can't dump an object that refers to itself (#{obj.class})"
      end
      TYPE_LINK + encode_fixnum(number)
    end

    # The name a class or module is loaded back by
    def class_path(mod)
      name = mod.respond_to?(:name) ? mod.name : mod.to_s
      if name.nil? || name.start_with?("#")
        raise TypeError, "can't dump anonymous #{mod.is_a?(Class) ? "class" : "module"} #{mod}"
      end
      name
    end

    def dump_bytes(str)
      encode_fixnum(str.bytesize) + str
    end

    # str with its encoding set, on a VM that has encodings: mruby/c has none
    def tag_encoding(str, name)
      str.force_encoding(name) if str.respond_to?(:force_encoding)
      str
    end

    # The record of str, marked as UTF-8 unless str is binary. Without the
    # mark a String is binary, as CRuby has it.
    def with_encoding(str, record)
      return record unless str.respond_to?(:force_encoding)
      return record if str.encoding.to_s == "ASCII-8BIT"
      TYPE_IVAR + record + encode_fixnum(1) + dump_symbol(:E) + TYPE_TRUE
    end

    # CRuby's Time#_dump: 8 bytes with the fields in UTC, then the offset
    # and the name of the zone as instance variables
    def dump_time(time, objs, ids)
      utc = time.getutc
      year = utc.year - 1900
      # how far the year is outside of the 16 bits it has
      beyond = 0
      if year < 0
        beyond = -year
        year = 0
      elsif 0xFFFF < year
        beyond = year - 0xFFFF
        year = 0xFFFF
      end
      usec = utc.usec
      is_utc = time.utc?
      # two 32-bit words in halves, which fit an Integer of 32 bits
      bytes = [
        (year & 3) << 14 | (utc.mon - 1) << 10 | utc.mday << 5 | utc.hour,
        1 << 15 | (is_utc ? 1 << 14 : 0) | year >> 2,
        usec & 0xFFFF,
        utc.min << 10 | utc.sec << 4 | usec >> 16
      ].pack('v*')
      bytes << dump_year_beyond(beyond) if 0 < beyond
      nano = utc.nsec % 1000
      result = TYPE_IVAR + TYPE_USERDEF + dump_symbol(class_path(time.class).to_sym) + dump_bytes(bytes)
      # its own instance variables come first
      ivars = time.instance_variables
      count = ivars.size
      result << encode_fixnum(count + (is_utc ? 1 : 2) + (nano == 0 ? 0 : 3))
      i = 0
      while i < count
        name = ivars[i]
        result << dump_symbol(name) << dump_object(time.instance_variable_get(name), objs, ids)
        i += 1
      end
      if nano != 0
        # the nanoseconds past the microsecond, and once more as decimal
        # digits of four bits each for Ruby 1.9.1
        digits = [nano / 100 << 4 | nano / 10 % 10]
        digits << (nano % 10 << 4) if nano % 10 != 0
        submicro = digits.pack('C*')
        objs << submicro
        result << dump_symbol(:nano_num) << dump_integer(nano, objs)
        result << dump_symbol(:nano_den) << dump_integer(1, objs)
        result << dump_symbol(:submicro) << TYPE_STRING << dump_bytes(submicro)
      end
      result << dump_symbol(:offset) << dump_integer(time.utc_offset, objs) unless is_utc
      result << dump_symbol(:zone)
      zone = time.zone
      return result << TYPE_NIL unless zone
      # a zone object goes by its name
      return result << dump_object(zone.name, objs, ids) unless zone.is_a?(String)
      objs << zone
      # a zone name is US-ASCII in CRuby: E is false
      result << TYPE_IVAR << TYPE_STRING << dump_bytes(zone) << encode_fixnum(1) << dump_symbol(:E) << TYPE_FALSE
    end

    # A count of bytes and the bytes, least significant first
    def dump_year_beyond(n)
      bytes = [] #: Array[Integer]
      while 0 < n
        bytes << (n & 0xFF)
        n >>= 8
      end
      encode_fixnum(bytes.size) + bytes.pack('C*')
    end

    def load_year_beyond(bytes)
      size, pos = decode_fixnum(bytes, 8)
      raise ArgumentError, "marshal data too short" if size < 0 || bytes.bytesize < pos + size
      n = 0
      i = size - 1
      while 0 <= i
        n = n << 8 | (bytes.getbyte(pos + i) || 0)
        i -= 1
      end
      n
    end

    # klass is Time or a subclass of it; offset is nil in UTC, and nano the
    # nanoseconds past the microsecond
    def load_time(klass, bytes, offset, nano)
      raise TypeError, "marshaled time format differ" if bytes.bytesize < 8
      w0 = (bytes.getbyte(0) || 0) | (bytes.getbyte(1) || 0) << 8
      w1 = (bytes.getbyte(2) || 0) | (bytes.getbyte(3) || 0) << 8
      w2 = (bytes.getbyte(4) || 0) | (bytes.getbyte(5) || 0) << 8
      w3 = (bytes.getbyte(6) || 0) | (bytes.getbyte(7) || 0) << 8
      # without this bit, the format of Ruby 1.6 and before
      raise TypeError, "marshaled time format differ" if w1 & 0x8000 == 0
      year = ((w1 & 0x3FFF) << 2 | w0 >> 14) + 1900
      if 8 < bytes.bytesize
        beyond = load_year_beyond(bytes)
        year = year == 1900 ? year - beyond : year + beyond
      end
      time = klass.utc(year, (w0 >> 10 & 15) + 1, w0 >> 5 & 31, w0 & 31,
                       w3 >> 10 & 63, w3 >> 4 & 63, (w3 & 15) << 16 | w2)
      time = time.__add_nsec(nano) if 0 < nano
      return time if w1 & 0x4000 != 0
      # an offset that is no number, or a day or more, is none, as in CRuby
      if offset.is_a?(Numeric) && -86400 < offset && offset < 86400
        time.getlocal(offset.to_i)
      else
        time.getlocal
      end
    end

    def no_ivar_state?(obj)
      i = 0
      while i < NO_IVAR_STATE.size
        name = NO_IVAR_STATE[i]
        return true if Object.const_defined?(name) && obj.is_a?(Object.const_get(name))
        i += 1
      end
      false
    end

    # An object as its class and instance variables, @ and all. An exception
    # has its message and backtrace first, as mesg and bt with no @, as
    # CRuby has them.
    def dump_plain_object(obj, objs, ids)
      ivars = obj.instance_variables
      body = ""
      count = ivars.size
      if obj.is_a?(Exception)
        body << dump_symbol(:mesg) << dump_object(obj.message, objs, ids)
        body << dump_symbol(:bt) << dump_object(obj.backtrace, objs, ids)
        count += 2
      end
      i = 0
      while i < ivars.size
        name = ivars[i]
        body << dump_symbol(name)
        body << dump_object(obj.instance_variable_get(name), objs, ids)
        i += 1
      end
      TYPE_OBJECT + dump_symbol(class_path(obj.class).to_sym) + encode_fixnum(count) + body
    end

    def dump_integer(n, objs)
      if n < FIXNUM_MIN || FIXNUM_MAX < n
        # an 'l' record has a number, an 'i' record has none
        objs << n
        dump_bignum(n)
      else
        TYPE_FIXNUM + encode_fixnum(n)
      end
    end

    # CRuby's w_long: 0 is one zero byte; 1..122 and -123..-1 are one byte,
    # shifted past the length bytes; anything else is a length (negative
    # for a negative number) and that many bytes, least significant first,
    # as many as the number needs before its sign bytes repeat
    def encode_fixnum(n)
      return "\x00" if n == 0
      return [n + 5].pack('C') if 0 < n && n < 123
      return [(n - 5) & 0xFF].pack('C') if -124 < n && n < 0
      bytes = [] #: Array[Integer]
      x = n
      while true
        bytes << (x & 0xFF)
        x >>= 8
        break if x == 0 || x == -1
      end
      len = x == 0 ? bytes.size : 256 - bytes.size
      ([len] + bytes).pack('C*')
    end

    # CRuby's Bignum record: '+' or '-', the magnitude's length in 16-bit
    # words, then its bytes, least significant first, an even count
    def dump_bignum(n)
      neg = n < 0
      bytes = [] #: Array[Integer]
      x = n
      i = 0
      while i < INT_BYTES
        bytes << (x & 0xFF)
        x >>= 8
        i += 1
      end
      if neg
        # two's complement, byte by byte: the magnitude of the least
        # Integer does not fit the Integer itself
        carry = 1
        i = 0
        while i < INT_BYTES
          b = (~bytes[i] & 0xFF) + carry
          bytes[i] = b & 0xFF
          carry = b >> 8
          i += 1
        end
      end
      while 1 < bytes.size && bytes[-1] == 0
        bytes.pop
      end
      bytes << 0 if (bytes.size & 1) == 1   # mruby/c has no Integer#odd?
      TYPE_BIGNUM + (neg ? '-' : '+') + encode_fixnum(bytes.size / 2) + bytes.pack('C*')
    end

    def dump_float(f)
      str = f.to_s
      TYPE_FLOAT + encode_fixnum(str.size) + str
    end

    def dump_string(s)
      with_encoding(s, TYPE_STRING + encode_fixnum(s.bytesize) + s)
    end

    # A name beyond ASCII is marked as UTF-8, as a String is: without the
    # mark CRuby reads a binary name, which is another Symbol
    def dump_symbol(sym)
      name = sym.to_s
      record = TYPE_SYMBOL + encode_fixnum(name.bytesize) + name
      return record unless name.respond_to?(:force_encoding)
      return record if name.bytesize == name.size
      TYPE_IVAR + record + encode_fixnum(1) + dump_symbol(:E) + TYPE_TRUE
    end

    # No method between dump_object and these two: mruby/c has a small
    # stack, and each level of nesting takes a call of each
    def dump_array(ary, objs, ids)
      link = dump_link(ary, ids)
      return link if link
      register(ary, objs, ids)
      result = TYPE_ARRAY + encode_fixnum(ary.size)
      i = 0
      while i < ary.size
        result << dump_object(ary[i], objs, ids)
        i += 1
      end
      result
    end

    def dump_hash(hash, objs, ids)
      link = dump_link(hash, ids)
      return link if link
      register(hash, objs, ids)
      result = TYPE_HASH + encode_fixnum(hash.size)
      keys = hash.keys
      i = 0
      while i < keys.size
        key = keys[i]
        result << dump_object(key, objs, ids)
        result << dump_object(hash[key], objs, ids)
        i += 1
      end
      result
    end

    # Raises unless data has its first size bytes. Every byte is asked for
    # here before it is read, and none that the object does not have, for
    # an IO may have no more.
    def need(data, size)
      if data.is_a?(Source)
        data.fill(size)
      elsif data.bytesize < size
        raise ArgumentError, "marshal data too short"
      end
    end

    def hooked?(data)
      data.is_a?(Source) && data.hooked?
    end

    # load_object, and then the freeze: and the proc of load. Only a load that
    # has one of them comes here.
    def load_value(data, pos, symbols, objects)
      start = pos
      number = objects.size
      obj, pos = load_object(data, pos, symbols, objects)
      type = data.getbyte(start)
      # CRuby's proc has a symbol once, but an object at each link to it. One
      # that a link in itself refers to is not ready for it.
      return [obj, pos] if type == 59   # ';'
      if type == 64   # '@'
        index, _ = decode_fixnum(data, start + 1)
        return [obj, pos] unless data.done?(index)
      else
        if number < objects.size
          # an object has its number before what is in it, but one that
          # _load makes after it, whatever 'I' are around it
          inner = start
          inner += 1 while data.getbyte(inner) == 73   # 'I'
          number = data.made if data.getbyte(inner) == 117   # 'u'
          data.done(number)
        end
        obj.freeze if data.freeze? && type != 99 && type != 109   # 'c', 'm'
      end
      obj = data.proc.call(obj) if data.proc
      [obj, pos]
    end

    def load_object(data, pos, symbols, objects)
      need(data, pos + 1)

      # compared as a byte, not with TYPE_*: that takes a new String for
      # each record
      type = data.getbyte(pos) || 0
      pos += 1

      case type
      when 48   # '0'
        [nil, pos]
      when 84   # 'T'
        [true, pos]
      when 70   # 'F'
        [false, pos]
      when 105   # 'i'
        load_integer(data, pos)
      when 108   # 'l'
        obj, pos = load_bignum(data, pos)
        objects << obj
        [obj, pos]
      when 102   # 'f'
        obj, pos = load_float(data, pos)
        objects << obj
        [obj, pos]
      when 34   # '"'
        obj, pos = load_string(data, pos)
        objects << obj
        [obj, pos]
      when 58   # ':'
        load_symbol(data, pos, symbols)
      when 59   # ';'
        load_symlink(data, pos, symbols)
      when 64   # '@'
        load_link(data, pos, objects)
      when 91   # '['
        load_array(data, pos, symbols, objects)
      when 123   # '{'
        load_hash(data, pos, symbols, objects)
      when 73   # 'I'
        load_ivar(data, pos, symbols, objects)
      when 111   # 'o'
        load_plain_object(data, pos, symbols, objects)
      when 85   # 'U'
        name, pos = load_typed_symbol(data, pos, symbols, objects)
        obj = allocate(path_to_class(name))
        objects << obj
        hooked = hooked?(data)
        value, pos = hooked ? load_value(data, pos, symbols, objects) : load_object(data, pos, symbols, objects)
        obj.marshal_load(value)
        [obj, pos]
      when 117   # 'u'
        name, pos = load_typed_symbol(data, pos, symbols, objects)
        str, pos = load_string(data, pos)
        obj = load_userdef(path_to_class(name), str, {})
        data.made = objects.size if data.is_a?(Source)
        objects << obj
        [obj, pos]
      when 99, 109   # 'c', 'm'
        obj, pos = load_class_or_module(data, pos, type)
        objects << obj
        [obj, pos]
      else
        raise ArgumentError, "unsupported type: #{type.to_s(16)}"
      end
    end

    def load_integer(data, pos)
      n, pos = decode_fixnum(data, pos)
      [n, pos]
    end

    def decode_length(data, pos)
      len, pos = decode_fixnum(data, pos)
      raise ArgumentError, "negative length" if len < 0
      [len, pos]
    end

    # CRuby's r_long
    def decode_fixnum(data, pos)
      need(data, pos + 1)

      c = data.getbyte(pos) || 0
      c -= 256 if 127 < c
      pos += 1
      return [0, pos] if c == 0
      if 0 < c
        return [c - 5, pos] if 4 < c && c < 128
        need(data, pos + c)
        x = 0
        i = 0
        while i < c
          x |= (data.getbyte(pos + i) || 0) << (8 * i)
          i += 1
        end
        [x, pos + c]
      else
        return [c + 5, pos] if -129 < c && c < -4
        c = -c
        need(data, pos + c)
        x = -1
        i = 0
        while i < c
          x &= ~(0xFF << (8 * i))
          x |= (data.getbyte(pos + i) || 0) << (8 * i)
          i += 1
        end
        [x, pos + c]
      end
    end

    # RangeError for a magnitude this VM's Integer cannot hold
    def load_bignum(data, pos)
      need(data, pos + 1)

      neg = (data.getbyte(pos) || 0) == 45   # '-'
      pos += 1
      len, pos = decode_length(data, pos)
      nbytes = len * 2
      need(data, pos + nbytes)
      top = nbytes - 1
      while 0 < top && (data.getbyte(pos + top) || 0) == 0
        top -= 1
      end
      if INT_BYTES <= top
        raise RangeError, "bignum too big to convert into Integer"
      end
      if top == INT_BYTES - 1 && 0x7F < (data.getbyte(pos + top) || 0)
        # only the least Integer itself has its top bit set: a '-' with
        # 0x80 followed by zeros
        fits = neg && (data.getbyte(pos + top) || 0) == 0x80
        i = 0
        while fits && i < top
          fits = (data.getbyte(pos + i) || 0) == 0
          i += 1
        end
        raise RangeError, "bignum too big to convert into Integer" unless fits
      end
      x = 0
      i = top
      while 0 <= i
        b = data.getbyte(pos + i) || 0
        x = neg ? x * 256 - b : x * 256 + b
        i -= 1
      end
      [x, pos + nbytes]
    end

    def load_float(data, pos)
      len, pos = decode_length(data, pos)
      need(data, pos + len)
      str = data.byteslice(pos, len) || ""
      [str.to_f, pos + len]
    end

    # The bytes of a String. It is binary unless load_ivar finds its encoding.
    def load_string(data, pos)
      len, pos = decode_length(data, pos)
      need(data, pos + len)
      [tag_encoding(data.byteslice(pos, len) || "", "ASCII-8BIT"), pos + len]
    end

    def load_symbol(data, pos, symbols)
      len, pos = decode_length(data, pos)
      need(data, pos + len)
      sym = tag_encoding(data.byteslice(pos, len) || "", "UTF-8").to_sym
      symbols << sym
      [sym, pos + len]
    end

    # ';' and the index of a symbol read before: CRuby writes each symbol
    # in full once, and by its index after that
    def load_symlink(data, pos, symbols)
      index, pos = decode_fixnum(data, pos)
      raise ArgumentError, "bad symbol" if index < 0 || symbols.size <= index
      [symbols[index], pos]
    end

    # '@' and the number of an object read before, in the order CRuby counts
    # them: an object comes before what is in it, but one that _load makes
    # after its instance variables
    def load_link(data, pos, objects)
      index, pos = decode_fixnum(data, pos)
      raise ArgumentError, "dump format error (unlinked)" if index < 0 || objects.size <= index
      [objects[index], pos]
    end

    def load_array(data, pos, symbols, objects)
      len, pos = decode_length(data, pos)
      ary = [] #: Array[untyped]
      objects << ary
      hooked = hooked?(data)
      i = 0
      while i < len
        elem, pos = hooked ? load_value(data, pos, symbols, objects) : load_object(data, pos, symbols, objects)
        ary << elem
        i += 1
      end
      [ary, pos]
    end

    def load_hash(data, pos, symbols, objects)
      len, pos = decode_length(data, pos)
      hash = {} #: Hash[untyped, untyped]
      objects << hash
      hooked = hooked?(data)
      i = 0
      while i < len
        key, pos = hooked ? load_value(data, pos, symbols, objects) : load_object(data, pos, symbols, objects)
        value, pos = hooked ? load_value(data, pos, symbols, objects) : load_object(data, pos, symbols, objects)
        hash[key] = value
        i += 1
      end
      [hash, pos]
    end

    def load_typed_symbol(data, pos, symbols, objects)
      sym, pos = load_object(data, pos, symbols, objects)
      raise ArgumentError, "dump format error (symbol expected)" unless sym.is_a?(Symbol)
      [sym.to_s, pos]
    end

    def load_class_or_module(data, pos, type)
      name, pos = load_string(data, pos)
      tag_encoding(name, "UTF-8")
      unless Object.const_defined?(:Module)
        raise ArgumentError, "can't load #{name}: no Module on this VM"
      end
      mod = path_to_class(name)
      if type == 99   # 'c'
        raise ArgumentError, "#{name} does not refer to class" unless mod.is_a?(Class)
      elsif !mod.is_a?(Module) || mod.is_a?(Class)
        raise ArgumentError, "#{name} does not refer to module"
      end
      [mod, pos]
    end

    def path_to_class(name)
      parts = name.split("::")
      mod = Object
      i = 0
      while i < parts.size
        part = parts[i]
        unless mod.const_defined?(part)
          raise ArgumentError, "undefined class/module #{name}"
        end
        mod = mod.const_get(part)
        i += 1
      end
      mod
    end

    def allocate(klass)
      unless klass.respond_to?(:allocate)
        raise TypeError, "can't load #{klass}: no allocate on this VM"
      end
      klass.allocate
    end

    def load_plain_object(data, pos, symbols, objects)
      name, pos = load_typed_symbol(data, pos, symbols, objects)
      klass = path_to_class(name)
      # a Time has no state in instance variables: CRuby refuses this record
      raise ArgumentError, "dump format error" if time_class?(klass)
      obj = allocate(klass)
      number = objects.size
      objects << obj
      count, pos = decode_fixnum(data, pos)
      hooked = hooked?(data)
      i = 0
      while i < count
        ivar, pos = load_object(data, pos, symbols, objects)
        value, pos = hooked ? load_value(data, pos, symbols, objects) : load_object(data, pos, symbols, objects)
        if obj.is_a?(Exception) && ivar == :mesg
          if value
            obj = obj.exception(value)     # another object
            objects[number] = obj
          end
        elsif obj.is_a?(Exception) && ivar == :bt
          obj.set_backtrace(value) if value # steep:ignore UnresolvedOverloading
        elsif ivar.to_s.start_with?("@")
          obj.instance_variable_set(ivar, value)
        end
        i += 1
      end
      [obj, pos]
    end

    # What _dump gave, or a Time, whose _dump and _load are CRuby's own
    def load_userdef(klass, str, ivars)
      if klass.respond_to?(:_load)
        set_ivars(str, ivars)
        return klass._load(str)
      end
      raise TypeError, "class #{klass} needs to have method '_load'" unless time_class?(klass)
      time = load_time(klass, str, ivars[:offset], nano_of(ivars))
      set_ivars(time, ivars)
      time
    end

    # CRuby keeps a fraction of a nanosecond too, which is dropped here
    def nano_of(ivars)
      num = ivars[:nano_num]
      den = ivars[:nano_den]
      return 0 unless num.is_a?(Integer) && den.is_a?(Integer) && 0 <= num && 0 < den
      nano = num / den
      nano < 1000 ? nano : 0
    end

    def set_ivars(obj, ivars)
      names = ivars.keys
      i = 0
      while i < names.size
        name = names[i]
        obj.instance_variable_set(name, ivars[name]) if name.to_s.start_with?("@")
        i += 1
      end
    end

    # Time or a class under it. mruby/c has neither Time nor superclass.
    def time_class?(klass)
      return false unless Object.const_defined?(:Time) && klass.is_a?(Class)
      while klass
        return true if klass == Time
        klass = klass.superclass
      end
      false
    end

    # An object and its instance variables. The encoding of a String is one:
    # E, true for UTF-8 and false for US-ASCII, which is UTF-8 here. Those of
    # a Time are its zone and its own. Others are read and dropped.
    def load_ivar(data, pos, symbols, objects)
      klass = nil
      str = ""
      obj = nil #: untyped
      need(data, pos + 1)
      if data.getbyte(pos) == 117   # 'u': _load wants the variables first
        name, pos = load_typed_symbol(data, pos + 1, symbols, objects)
        klass = path_to_class(name)
        str, pos = load_string(data, pos)
        obj = str
      else
        obj, pos = load_object(data, pos, symbols, objects)
      end

      count, pos = decode_fixnum(data, pos)
      ivars = {} #: Hash[Symbol, untyped]
      hooked = hooked?(data)
      # _load may make others for the variables
      made = data.made if data.is_a?(Source)
      i = 0
      while i < count
        ivar, pos = load_typed_symbol(data, pos, symbols, objects)
        value, pos = hooked ? load_value(data, pos, symbols, objects) : load_object(data, pos, symbols, objects)
        ivars[ivar.to_sym] = value
        i += 1
      end

      tag_encoding(obj, "UTF-8") if obj.is_a?(String) && ivars.has_key?(:E)
      if klass
        obj = load_userdef(klass, str, ivars)
        made = objects.size
        objects << obj
      end
      data.made = made || 0 if data.is_a?(Source)
      [obj, pos]
    end
  end
end
