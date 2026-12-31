#
# JSON library for PicoRuby
# This is a simple JSON parser and generator for PicoRuby.
# It is designed to be small and simple, not to be fast or complete.
#
# Author: Hitoshi HASUMI
# License: MIT
#


module JSON

  # The version of the json gem that JSON::Coder and strict: follow. A library
  # asks it what the block of a Coder is called with.
  VERSION = "2.15.2"

  class JSONError < StandardError; end
  class ParserError < JSONError; end
  class GeneratorError < JSONError; end
  class NestingError < ParserError; end
  UnparserError = GeneratorError
  class DiggerError < JSONError; end

  # Parser and Digger scan the source by byte offset with getbyte/byteslice.
  # With MRB_UTF8_STRING, String#[] by character index walks the string from
  # its head whenever it holds a multibyte character, which made a whole parse
  # quadratic in the input length.
  module Common
    def expect(byte)
      if @json.getbyte(@index) != byte
        raise JSON::ParserError.new("Expected '#{byte.chr}' at index #{@index}, but got '#{@json.byteslice(@index, 1)}'")
      end
      @index += 1
    end

    def skip_whitespace
      json = @json
      index = @index
      while true
        byte = json.getbyte(index)
        # ' ', "\t", "\n", "\r"
        break unless byte == 32 || byte == 9 || byte == 10 || byte == 13
        index += 1
      end
      @index = index
    end

    def parse_true
      expect_sequence('true')
      true
    end

    def parse_false
      expect_sequence('false')
      false
    end

    def parse_null
      expect_sequence('null')
      nil
    end

    def expect_sequence(sequence)
      len = sequence.bytesize
      if @json.byteslice(@index, len) != sequence
        raise JSON::ParserError.new("Expected '#{sequence}' at index #{@index}")
      end
      @index += len
    end
  end

  # The options of generate as an object, as CRuby's JSON::State: indent,
  # space, space_before, object_nl, array_nl, allow_nan, max_nesting,
  # ascii_only, depth, strict, as_json. A library that formats JSON itself may
  # pass one to to_json.
  class State
    attr_accessor :indent, :space, :space_before, :object_nl, :array_nl,
                  :allow_nan, :max_nesting, :ascii_only, :depth, :script_safe,
                  :strict, :as_json

    def self.from_state(opts)
      case opts
      when State then opts
      when Hash then new(opts)
      else new
      end
    end

    def initialize(opts = nil)
      @indent = ''
      @space = ''
      @space_before = ''
      @object_nl = ''
      @array_nl = ''
      @allow_nan = false
      @max_nesting = 100
      @ascii_only = false
      @depth = 0
      @script_safe = false
      @strict = false
      @as_json = false
      configure(opts) if opts
    end

    def configure(opts)
      opts.each do |key, value|
        case key.to_sym
        when :indent then @indent = value
        when :space then @space = value
        when :space_before then @space_before = value
        when :object_nl then @object_nl = value
        when :array_nl then @array_nl = value
        when :allow_nan then @allow_nan = value
        when :max_nesting then @max_nesting = value || 0
        when :ascii_only then @ascii_only = value
        when :depth then @depth = value
        when :script_safe, :escape_slash then @script_safe = value
        when :strict then @strict = value
        when :as_json then @as_json = value || false
        end
      end
      self
    end
    alias merge configure

    def allow_nan?
      @allow_nan
    end

    def ascii_only?
      @ascii_only
    end

    def script_safe?
      @script_safe
    end

    def strict?
      @strict
    end

    def check_circular?
      @max_nesting != 0
    end

    def [](name)
      respond_to?(name) ? __send__(name) : nil
    end

    def []=(name, value)
      configure(name => value)
    end

    def to_h
      { indent: @indent, space: @space, space_before: @space_before, object_nl: @object_nl,
        array_nl: @array_nl, allow_nan: @allow_nan, max_nesting: @max_nesting,
        ascii_only: @ascii_only, depth: @depth, script_safe: @script_safe, strict: @strict,
        as_json: @as_json }
    end
    alias to_hash to_h

    def generate(obj)
      JSON::Generator.new(obj, self).generate
    end
  end

  PRETTY_STATE_PROTOTYPE = { indent: '  ', space: ' ', object_nl: "\n", array_nl: "\n" }

  # A piece of JSON text that goes into the output as it is
  class Fragment
    attr_reader :json

    def initialize(json)
      @json = json
    end

    def to_json(*)
      @json
    end

    def ==(other)
      other.is_a?(Fragment) && other.json == @json
    end
  end

  # The options of parse and generate in one object, with a block that turns
  # what JSON has no value for into something it has:
  #
  #   coder = JSON::Coder.new { |object, is_key| object.to_s }
  #   coder.dump([1..2])  #=> '["1..2"]'
  #
  # It generates with strict: true, so to_json is not called. The block gets the
  # objects of any class but Hash, Array, String, Symbol, Integer, Float, true,
  # false, nil and Fragment, those of a subclass too, the keys that are no
  # String or Symbol with is_key true, and NaN and Infinity without allow_nan:.
  class Coder
    def initialize(opts = nil, &as_json)
      @opts = opts ? opts.dup : nil
      state = State.new(opts)
      state.strict = true
      state.as_json = as_json if as_json
      @state = state
    end

    # dump(object, io = nil) -> the JSON text, or io when given
    def dump(object, io = nil)
      text = @state.generate(object)
      return text unless io
      io.write(text)
      io
    end
    alias generate dump

    def load(source)
      JSON.parse(source, @opts)
    end
    alias parse load

    def load_file(path)
      load(File.read(path))
    end
  end

  # parse(source, symbolize_names: false, max_nesting: 100, allow_nan: false,
  #   allow_trailing_comma: false, freeze: false, on_load: nil) -> the value.
  # max_nesting: false or 0 sets no limit. allow_nan: true reads NaN, Infinity
  # and -Infinity. allow_trailing_comma: true takes one ',' after the last
  # element of an Array or a Hash. freeze: true freezes the value and all that
  # is in it, except on mruby/c, which cannot freeze an object. on_load: is
  # called with each value, the inner ones and the keys first, and what it
  # returns takes the place of the value. The other
  # options of CRuby's parse, such as create_additions, are accepted and ignored.
  def self.parse(json, opts = nil)
    parse_source(json, opts, 100, false)
  end

  # parse, with no limit of the nesting and with NaN and Infinity, unless
  # max_nesting: and allow_nan: say otherwise
  def self.parse!(json, opts = nil)
    parse_source(json, opts, 0, true)
  end

  def self.parse_source(json, opts, max_nesting, allow_nan)
    raise TypeError, "no implicit conversion of nil into String" if json.nil?
    symbolize = false
    trailing_comma = false
    freeze = false
    on_load = nil #: untyped
    if opts.is_a?(Hash)
      symbolize = true if opts[:symbolize_names] || opts["symbolize_names"]
      max_nesting = opts[:max_nesting] || 0 if opts.has_key?(:max_nesting)
      allow_nan = opts[:allow_nan] ? true : false if opts.has_key?(:allow_nan)
      trailing_comma = true if opts[:allow_trailing_comma]
      freeze = true if opts[:freeze]
      on_load = opts[:on_load]
    end
    JSON::Parser.new(json, symbolize, max_nesting, allow_nan, trailing_comma, freeze, on_load).parse
  end

  # load(source) -> the value, nil for nil or an empty source. Like parse!,
  # it has no limit of the nesting, and reads NaN and Infinity. proc is the
  # on_load: of parse.
  def self.load(source, proc = nil, opts = nil)
    if opts.nil? && proc.is_a?(Hash)
      opts = proc
      proc = nil
    end
    source = source.read if source.respond_to?(:read)
    source = 'null' if source.nil? || source.to_s.strip.empty?
    if proc
      options = {on_load: proc} #: Hash[untyped, untyped]
      opts = opts ? options.merge(opts) : options
    end
    parse!(source, opts)
  end

  def self.[](object, opts = nil)
    object.is_a?(String) ? parse(object, opts) : generate(object, opts)
  end

  # generate(obj, opts = nil) -> String; opts is a Hash or a State
  def self.generate(obj, opts = nil)
    JSON::Generator.new(obj, opts ? State.from_state(opts) : nil).generate
  end

  def self.unparse(obj, opts = nil)
    generate(obj, opts)
  end

  def self.fast_generate(obj, opts = nil)
    generate(obj, opts)
  end

  def self.pretty_generate(obj, opts = nil)
    state = State.new(PRETTY_STATE_PROTOTYPE)
    state.configure(opts.is_a?(State) ? opts.to_h : opts) if opts
    JSON::Generator.new(obj, state).generate
  end

  def self.pretty_unparse(obj, opts = nil)
    pretty_generate(obj, opts)
  end

  # dump(obj, io = nil, limit = nil, opts = nil) -> the JSON text, written to
  # io when given. Unlike generate, it writes NaN and Infinity, which load
  # reads. limit is the max_nesting: of generate, 0 for none; dump(obj, limit)
  # and dump(obj, opts) leave out what is before them.
  def self.dump(obj, io = nil, limit = nil, opts = nil)
    if opts.nil?
      if limit.is_a?(Hash)
        opts = limit
        limit = nil
      elsif limit.nil? && io.is_a?(Hash)
        opts = io
        io = nil
      end
    end
    if limit.nil? && io && !io.respond_to?(:write)
      limit = io
      io = nil
    end
    state = State.new(allow_nan: true)
    if limit
      raise TypeError, "limit must be an Integer" unless limit.is_a?(Integer)
      raise ArgumentError, "limit must be >= 0 (got #{limit})" if limit < 0
      state.max_nesting = limit
    end
    state.configure(opts) if opts
    text = generate(obj, state)
    if io
      io.write(text)
      io
    else
      text
    end
  end

  def self.state
    State
  end

  def self.parser
    Parser
  end

  def self.generator
    Generator
  end

  # Digger class is to dig into the JSON object especially dedicated
  # to the small memory environment.
  # It does not parse the whole JSON object but it scans the JSON string
  # and extract a part of the JSON object.
  #
  # Usage:
  #   json = <<~JSON
  #     [{"id":"02e548eb-900d-4de4-93d8-xxxxxxxxxxxx","device":{"name":"MyName","id":"9b098976-98fb-439f-ac09-xxxxxxxxxxxx","created_at":"2024-09-19T01:08:25Z","updated_at":"2024-09-19T08:53:00Z","mac_address":"f0:08:d1:ea:da:00","bt_mac_address":"f0:08:d1:ea:da:02","serial_number":"4W121010002448","firmware_version":"Remo-E-lite/1.10.0","temperature_offset":0,"humidity_offset":0},"model":{"id":"7f3de26b-0afa-44fe-8680-xxxxxxxxxxxx","manufacturer":"","name":"Smart Meter","image":"ico_smartmeter"},"type":"EL_SMART_METER","nickname":"NyNickname","image":"ico_smartmeter","settings":null,"aircon":null,"signals":[],"smart_meter":{"echonetlite_properties":[{"name":"coefficient","epc":211,"val":"1","updated_at":"2024-09-20T01:44:15Z"},{"name":"cumulative_electric_energy_effective_digits","epc":215,"val":"6","updated_at":"2024-09-20T01:44:15Z"},{"name":"normal_direction_cumulative_electric_energy","epc":224,"val":"80481","updated_at":"2024-09-20T01:44:15Z"},{"name":"cumulative_electric_energy_unit","epc":225,"val":"1","updated_at":"2024-09-20T01:44:15Z"},{"name":"reverse_direction_cumulative_electric_energy","epc":227,"val":"9","updated_at":"2024-09-20T01:44:15Z"},{"name":"measured_instantaneous","epc":231,"val":"599","updated_at":"2024-09-20T01:46:14Z"}]}}]
  #   JSON
  #
  #   json = '[{"device":{"name":"Remo"}}, {"device":{"name":null}}]'
  #   JSON::Digger.new(json).dig(0, 'device', 'name')
  #   => Digger object
  #   JSON::Digger.new(json).dig(0, 'device', 'name').parse
  #   => "Remo"
  #   JSON::Digger.new(json).dig(0, 'device')
  #   => Digger object
  #   JSON::Digger.new(json).dig(0, 'device').parse
  #   => {"name"=>"Remo"}
  #   JSON::Digger.new(json).dig(1, 'device', 'name').parse
  #   => nil
  #   JSON::Digger.new(json).dig(0, 'device').dig('name').parse
  #   => "Remo"
  #   JSON::Digger.new(json).dig(3, 'device', 'name')
  #   => JSON::DiggerError: Array index out of range
  #   JSON::Digger.new(json).dig(1, '___device', 'name')
  #   => JSON::DiggerError: Key not found: ___device
  #
  class Digger
    include JSON::Common

    def initialize(json)
      @json = json
      reset
    end

    # attr_reader :json

    def dig(*keys)
      ki = 0
      while ki < keys.size
        key = keys[ki]
        case key
        when Integer
          if key < 0
            raise ArgumentError.new("Negative index is not supported")
          end
          # @type var key: Integer
          dig_array(key)
        when String
          # @type var key: String
          dig_object(key)
        else
          raise ArgumentError.new("Unsupported type: #{key.class}")
        end
        @json = @json.byteslice(@start_index, @index - @start_index) || ""
        @json.strip!
        reset
        # p @json
        ki += 1
      end
      return self
    end

    def parse
      JSON.parse(@json)
    end

    # private

    def reset
      @start_index = 0
      @index = 0
      @stack = []
    end

    def push_stack(type)
      @stack.push(type)
      #puts "push_stack: #{@stack}, index: #{@index}"
    end

    def pop_stack
      @stack.pop
      #puts "pop_stack: #{@stack}, index: #{@index}"
    end

    def dig_string(need_return)
      skip_whitespace
      expect(34) # '"'
      json = @json
      string_start = @index
      index = string_start
      while byte = json.getbyte(index)
        if byte == 92 # '\\'
          index += 2
        elsif byte == 34 # '"'
          @index = index + 1
          if need_return
            return json.byteslice(string_start, index - string_start)
          end
          return nil
        else
          index += 1
        end
      end
      @index = index
      raise JSON::DiggerError.new("Unterminated string")
    end

    def dig_number
      json = @json
      index = @index
      while byte = json.getbyte(index)
        # '-', '+', '.', 'e', 'E', '0'..'9'
        if byte == 45 || byte == 43 || byte == 46 || byte == 101 || byte == 69 || (48 <= byte && byte <= 57)
          index += 1
        else
          break
        end
      end
      @index = index
    end

    def dig_object(key)
      push_stack(:object)
      skip_whitespace
      expect(123) # '{'
      skip_whitespace
      while byte = @json.getbyte(@index)
        if byte == 125 # '}'
          @index += 1
          if @stack[-1] == :object
            pop_stack
            break
          end
        end
        found_key = dig_string(true)
        if key && found_key == key
          skip_whitespace
          expect(58) # ':'
          @start_index = @index
          dig_value
          return
        else
          skip_whitespace
          expect(58) # ':'
          dig_value
          skip_whitespace
          if @json.getbyte(@index) == 125 # '}' # && @stack[-1] == :object
            @index += 1
            pop_stack
            break
          end
          expect(44) # ','
          skip_whitespace
        end
      end
      if key
        raise JSON::DiggerError.new("Key not found: #{key}")
      end
    end

    def dig_value
      skip_whitespace
      byte = @json.getbyte(@index)
      case byte
      when 123 # '{'
        dig_object(nil)
      when 91 # '['
        dig_array(nil)
      when 34 # '"'
        dig_string(false)
      when 116 # 't'
        parse_true
      when 102 # 'f'
        parse_false
      when 110 # 'n'
        parse_null
      when 45, 48 # '-', '0'
        dig_number
      else
        if byte && 49 <= byte && byte <= 57 # from '1' to '9'
          dig_number
        else
          @index += 1
        end
      end
    end

    def dig_array(array_pos)
      push_stack(:array)
      skip_whitespace
      expect(91) # '['
      skip_whitespace
      current_array_pos = 0
      found = false
      @start_index = @index if array_pos
      while byte = @json.getbyte(@index)
        case byte
        when 93 # ']'
          # The element dug up ends before it
          @index += 1 unless array_pos
          pop_stack
          break
        when 44 # ','
          if array_pos && current_array_pos == array_pos && @stack[-1] == :array
            pop_stack
            break
          end
          @index += 1
          if @stack[-1] == :array
            if array_pos
              @start_index = @index
              current_array_pos += 1
            end
          end
        when 32, 9, 10, 13 # ' ', "\t", "\n", "\r"
          # dig_value would take a ',' after whitespace for a value
          @index += 1
        else
          found = true if current_array_pos == array_pos
          dig_value
        end
      end
      if array_pos && !found
        raise JSON::DiggerError.new("Array index out of range")
      end
    end
  end

  class Generator
    # state: nil for the compact output, or a State with the indent, the
    # separators and allow_nan
    def initialize(obj, state = nil)
      @obj = obj
      @state = state
      @depth = state ? state.depth : 0
      @strict = state ? state.strict? : false
    end

    def generate(obj = @obj)
      obj = strict_value(obj) if @strict
      case obj
      when Hash
        generate_object(obj)
      when Array
        generate_array(obj)
      when String
        generate_string(obj)
      when Symbol
        generate_string(obj.to_s)
      when Integer
        obj.to_s
      when Float
        generate_float(obj)
      when TrueClass
        "true"
      when FalseClass
        "false"
      when NilClass
        'null'
      when Fragment
        obj.json
      else
        # any other object writes itself with its to_json, as in CRuby;
        # Object#to_json writes its to_s. A State carries the depth here,
        # so a to_json that generates with it goes on from this depth. The
        # argument is always a State, as in CRuby, also for the compact output.
        if obj.respond_to?(:to_json)
          state = @state || State.new
          depth = state.depth
          state.depth = @depth
          begin
            obj.to_json(state)
          ensure
            state.depth = depth
          end
        else
          generate_string(obj.to_s)
        end
      end
    end

    # private

    # strict: true. The value itself, or what as_json makes of an object that
    # JSON has no value for.
    def strict_value(obj)
      return obj if json_value?(obj)
      as_json = @state&.as_json
      if as_json
        value = as_json.call(obj, false)
        return value if json_value?(value)
        from_float = Float === obj
        to_float = Float === value
        if (from_float || to_float) && !(from_float && to_float && value.to_s == obj.to_s)
          # A NaN or an Infinity, and what comes for one, is converted in turn
          @depth += 1
          check_nesting
          value = strict_value(value)
          @depth -= 1
          return value
        end
        obj = value
      end
      raise JSON::GeneratorError.new("#{Float === obj ? obj : class_name(obj)} not allowed in JSON")
    end

    def strict_key(key)
      return key if String === key || Symbol === key
      as_json = @state&.as_json
      if as_json
        key = as_json.call(key, true)
        return key if String === key || Symbol === key
      end
      raise JSON::GeneratorError.new("#{class_name(key)} not allowed as object key in JSON")
    end

    # A BasicObject does not answer class. inspect, as to_s of a class on
    # mruby/c calls the to_s that the class defines for its objects.
    def class_name(obj)
      Object === obj ? obj.class.inspect : "BasicObject"
    end

    # Compares the class: an object of a subclass may have more to it than the
    # JSON value, so it is for as_json to say. case comes first, as a
    # BasicObject does not answer class.
    def json_value?(obj)
      case obj
      when Float
        return true if !special_float?(obj)
        @state&.allow_nan? ? true : false
      when Symbol, Integer, NilClass, TrueClass, FalseClass
        true
      when String, Hash, Array, Fragment
        klass = obj.class
        klass == String || klass == Hash || klass == Array || klass == Fragment
      else
        false
      end
    end

    def generate_object(obj)
      state = @state
      strict = @strict
      keys = obj.keys
      keys_size = keys.size
      return '{}' if keys_size == 0
      @depth += 1
      check_nesting
      result = '{'
      if state
        result << state.object_nl
        indent = state.indent * @depth
      end
      i = 0
      while i < keys_size
        if 0 < i
          result << ','
          result << state.object_nl if state
        end
        key = keys[i]
        name = strict ? strict_key(key) : key
        result << indent.to_s if state
        result << generate_string(name.to_s)
        result << state.space_before if state
        result << ':'
        result << state.space if state
        result << generate(obj[key])
        i += 1
      end
      @depth -= 1
      if state
        result << state.object_nl
        result << state.indent * @depth
      end
      result << '}'
    end

    def generate_array(obj)
      state = @state
      obj_size = obj.size
      return '[]' if obj_size == 0
      @depth += 1
      check_nesting
      result = '['
      if state
        result << state.array_nl
        indent = state.indent * @depth
      end
      i = 0
      while i < obj_size
        if 0 < i
          result << ','
          result << state.array_nl if state
        end
        result << indent.to_s if state
        result << generate(obj[i])
        i += 1
      end
      @depth -= 1
      if state
        result << state.array_nl
        result << state.indent * @depth
      end
      result << ']'
    end

    def check_nesting
      state = @state
      max = state ? state.max_nesting : 100
      if max && max > 0 && @depth > max
        raise JSON::NestingError.new("nesting of #{@depth} is too deep")
      end
    end

    HEX_CHARS = "0123456789abcdef"

    # Scans the bytes and copies each run of plain ones with one byteslice;
    # bytes of a multibyte character pass through, so a UTF-8 string
    # costs no per-character work, unless ascii_only has it escaped.
    def generate_string(str)
      check_utf8(str)
      result = '"'
      state = @state
      script_safe = state ? state.script_safe? : false
      ascii_only = state ? state.ascii_only? : false
      run_start = 0
      index = 0
      while byte = str.getbyte(index)
        escaped = if byte == 34 then '\\"'
                  elsif byte == 92 then '\\\\'
                  elsif byte == 47 && script_safe then '\\/'
                  elsif byte == 226 && script_safe && str.getbyte(index + 1) == 128 &&
                        ((last = str.getbyte(index + 2)) == 168 || last == 169)
                    last == 168 ? '\\u2028' : '\\u2029'
                  elsif byte >= 32 then ascii_only && byte >= 128 ? escape_multibyte(str, index) : nil
                  elsif byte == 8 then '\\b'
                  elsif byte == 12 then '\\f'
                  elsif byte == 10 then '\\n'
                  elsif byte == 13 then '\\r'
                  elsif byte == 9 then '\\t'
                  else '\\u00' + HEX_CHARS[byte >> 4].to_s + HEX_CHARS[byte & 0x0f].to_s
                  end
        if escaped
          result << str.byteslice(run_start, index - run_start).to_s if run_start < index
          result << escaped
          index += multibyte_size(byte) - 1 if byte >= 128
          run_start = index + 1
        end
        index += 1
      end
      result << str.byteslice(run_start, index - run_start).to_s if run_start < index
      result << '"'
      result
    end

    # JSON is UTF-8. A binary String passes when its bytes are, though it is
    # not marked so. On a VM built without UTF-8 there is nothing to ask.
    def check_utf8(str)
      return unless str.respond_to?(:valid_encoding?)
      if str.respond_to?(:force_encoding) && str.encoding.to_s == "ASCII-8BIT"
        str = str.dup.force_encoding("UTF-8")
      end
      return if str.valid_encoding?
      raise JSON::GeneratorError.new("source sequence is illegal/malformed utf-8")
    end

    # The bytes of the character that begins with a byte from 128 on
    def multibyte_size(byte)
      byte < 0xE0 ? 2 : (byte < 0xF0 ? 3 : 4)
    end

    # The \u sequence of the character at the index, or the two of a
    # surrogate pair
    def escape_multibyte(str, index)
      byte = str.getbyte(index).to_i
      size = multibyte_size(byte)
      code = byte & (0x7F >> size)
      i = 1
      while i < size
        trail = str.getbyte(index + i) || 0
        code = trail & 0xC0 == 0x80 ? (code << 6) | (trail & 0x3F) : -1
        break if code < 0
        i += 1
      end
      # The least code of the size: less is an overlong sequence, or a byte
      # that begins no character
      least = size == 2 ? 0x80 : (size == 3 ? 0x800 : 0x10000)
      if byte < 0xC0 || 0xF7 < byte || code < least || 0x10FFFF < code || (0xD800 <= code && code <= 0xDFFF)
        raise JSON::GeneratorError.new("source sequence is illegal/malformed utf-8")
      end
      return escape_code(code) if code < 0x10000
      code -= 0x10000
      escape_code(0xD800 + (code >> 10)) + escape_code(0xDC00 + (code & 0x3FF))
    end

    def escape_code(code)
      '\\u' + HEX_CHARS[code >> 12].to_s + HEX_CHARS[(code >> 8) & 0x0f].to_s +
        HEX_CHARS[(code >> 4) & 0x0f].to_s + HEX_CHARS[code & 0x0f].to_s
    end

    INFINITY = 1.0 / 0

    # mruby/c has neither nan? nor infinite?: NaN is the Float that is not
    # equal to itself
    def special_float?(obj)
      obj != obj || obj == INFINITY || obj == -INFINITY
    end

    def generate_float(obj)
      if special_float?(obj)
        state = @state
        unless state && state.allow_nan?
          raise JSON::GeneratorError.new("#{obj} not allowed in JSON")
        end
        return obj != obj ? 'NaN' : (obj > 0 ? 'Infinity' : '-Infinity')
      end
      obj.to_s
    end
  end

  class Parser
    include JSON::Common

    def initialize(json, symbolize_names = false, max_nesting = 100, allow_nan = false,
                   allow_trailing_comma = false, freeze = false, on_load = nil)
      @json = json
      @index = 0
      @symbolize_names = symbolize_names
      @max_nesting = max_nesting
      @allow_nan = allow_nan
      @allow_trailing_comma = allow_trailing_comma
      # mruby/c has no freeze
      @can_freeze = json.respond_to?(:freeze) ? true : false
      @freeze = freeze && @can_freeze
      @on_load = on_load
    end

    # The whole source, with nothing but white space after the value
    def parse
      result = parse_value
      skip_whitespace
      if @json.getbyte(@index)
        raise JSON::ParserError.new("Unexpected character at index #{@index}")
      end
      result
    end

    # private

    # The value at the index, with all that is in it. The open Arrays and
    # Hashes are kept on a stack, not in calls of this method: a source
    # nested a few dozen levels deep would overrun the registers of mruby/c.
    def parse_value
      json = @json
      stack = [] #: Array[untyped]
      keys = [] #: Array[untyped]
      container = nil #: untyped
      key = nil #: untyped
      closing = 93 # what ends the container: ']', or '}' of a Hash
      while true
        skip_whitespace
        byte = json.getbyte(@index)
        case byte
        when 123, 91 # '{', '['
          value = byte == 123 ? {} : [] #: untyped
          @index += 1
          skip_whitespace
          if json.getbyte(@index) == byte + 2 # '}', ']'
            @index += 1
          else
            stack.push(container)
            keys.push(key)
            check_nesting(stack.size)
            container = value
            closing = byte + 2
            key = byte == 123 ? parse_key : nil
            next
          end
        when 34 # '"'
          value = parse_string
        when 45, 48, 49, 50, 51, 52, 53, 54, 55, 56, 57 # '-', '0'..'9'
          if byte == 45 && json.getbyte(@index + 1) == 73 # '-I'
            value = parse_nan('-Infinity', -1.0 / 0)
          else
            value = parse_number
          end
        when 116 # 't'
          value = parse_true
        when 102 # 'f'
          value = parse_false
        when 110 # 'n'
          value = parse_null
        when 78 # 'N'
          value = parse_nan('NaN', 0.0 / 0)
        when 73 # 'I'
          value = parse_nan('Infinity', 1.0 / 0)
        else
          raise JSON::ParserError.new("Unexpected character at index #{@index}")
        end

        # Put the value where it belongs. One that ends its container makes
        # that the next value.
        while true
          value.freeze if @freeze
          value = @on_load.call(value) if @on_load
          return value if container.nil?
          if closing == 125
            container[key] = value
          else
            container << value
          end
          skip_whitespace
          if json.getbyte(@index) != closing
            expect(44) # ','
            skip_whitespace if @allow_trailing_comma
            unless @allow_trailing_comma && json.getbyte(@index) == closing
              key = parse_key if closing == 125
              break
            end
          end
          @index += 1
          value = container
          container = stack.pop
          closing = container.is_a?(Hash) ? 125 : 93
          key = keys.pop
        end
      end
    end

    # NaN, Infinity or -Infinity, which are no JSON
    def parse_nan(sequence, value)
      index = @index
      expect_sequence(sequence)
      raise JSON::ParserError.new("#{sequence} not allowed at index #{index}") unless @allow_nan
      value
    end

    # The key of a Hash and the ':' after it
    def parse_key
      skip_whitespace
      if @json.getbyte(@index) != 34 # '"'
        raise JSON::ParserError.new("Expected string key at index #{@index}")
      end
      key = parse_string
      skip_whitespace
      expect(58) # ':'
      name = @symbolize_names ? key.to_sym : key #: untyped
      if @on_load
        name.freeze if @can_freeze
        name = @on_load.call(name)
      end
      name
    end

    # An empty Array or Hash is no level of its own, as in CRuby
    def check_nesting(depth)
      if 0 < @max_nesting && @max_nesting < depth
        raise JSON::NestingError.new("nesting of #{depth} is too deep")
      end
    end

    # Copies each run of plain bytes with one byteslice, and decodes an escape
    # sequence where it is met.
    def parse_string
      json = @json
      index = @index + 1  # Skip opening quote
      run_start = index
      result = ''
      while true
        byte = json.getbyte(index)
        if byte == 34 # '"'
          break
        elsif byte == 92 # '\\'
          result << json.byteslice(run_start, index - run_start).to_s if run_start < index
          index = parse_escape(result, index + 1)
          run_start = index
        elsif byte
          # A plain byte. The truth test costs no method search; nil? on
          # an Integer searched Kernel#nil? for every byte of a string.
          if byte < 32
            raise JSON::ParserError.new("Control character in string at index #{index}")
          end
          index += 1
        else
          raise JSON::ParserError.new("Unterminated string")
        end
      end
      if run_start < index
        run = json.byteslice(run_start, index - run_start).to_s
        # A string with no escape needs no copy of its own
        if result.empty?
          result = run
        else
          result << run
        end
      end
      @index = index + 1  # Skip closing quote
      result
    end

    # Appends the character an escape sequence stands for to result, and
    # returns the index just past the sequence. index points past the '\\'.
    def parse_escape(result, index)
      case @json.getbyte(index)
      when 34 # '"'
        result << '"'
      when 92 # '\\'
        result << '\\'
      when 47 # '/'
        result << '/'
      when 98 # 'b'
        result << "\b"
      when 102 # 'f'
        result << "\f"
      when 110 # 'n'
        result << "\n"
      when 114 # 'r'
        result << "\r"
      when 116 # 't'
        result << "\t"
      when 117 # 'u'
        code = parse_hex4(index + 1)
        index += 4
        # A high surrogate followed by \uDC00-\uDFFF spells one character;
        # either alone spells none
        if 0xD800 <= code && code <= 0xDFFF
          low = 0
          if code <= 0xDBFF && @json.getbyte(index + 1) == 92 && @json.getbyte(index + 2) == 117
            low = parse_hex4(index + 3)
          end
          unless 0xDC00 <= low && low <= 0xDFFF
            raise JSON::ParserError.new("Incomplete surrogate pair at index #{index - 5}")
          end
          code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
          index += 6
        end
        result << utf8_encode(code)
      when nil
        raise JSON::ParserError.new("Unterminated escape sequence")
      else
        raise JSON::ParserError.new("Unknown escape sequence: \\#{@json.byteslice(index, 1)}")
      end
      index + 1
    end

    def parse_hex4(index)
      json = @json
      code = 0
      i = 0
      while i < 4
        byte = json.getbyte(index + i)
        if byte.nil?
          raise JSON::ParserError.new("Incomplete unicode escape sequence")
        elsif 48 <= byte && byte <= 57 # '0'..'9'
          code = (code << 4) + byte - 48
        elsif 97 <= byte && byte <= 102 # 'a'..'f'
          code = (code << 4) + byte - 87
        elsif 65 <= byte && byte <= 70 # 'A'..'F'
          code = (code << 4) + byte - 55
        else
          raise JSON::ParserError.new("Invalid hex in unicode escape: #{json.byteslice(index + i, 1)}")
        end
        i += 1
      end
      code
    end

    # On mruby, pack('U') gives a UTF-8 text string. pack('C*') gives a
    # binary one, which makes the string it is appended to binary too, so
    # an escaped U+3042 would count 3 characters. mruby/c has no 'U' and
    # no encodings.
    def utf8_encode(code)
      return [code].pack('U') unless RUBY_ENGINE == "mruby/c"
      if code < 0x80
        [code].pack('C*')
      elsif code < 0x800
        [0xC0 | (code >> 6), 0x80 | (code & 0x3F)].pack('C*')
      elsif code < 0x10000
        [0xE0 | (code >> 12), 0x80 | ((code >> 6) & 0x3F), 0x80 | (code & 0x3F)].pack('C*')
      else
        [0xF0 | (code >> 18), 0x80 | ((code >> 12) & 0x3F),
         0x80 | ((code >> 6) & 0x3F), 0x80 | (code & 0x3F)].pack('C*')
      end
    end

    def parse_number
      json = @json
      start = @index
      index = start
      is_float = false
      index += 1 if json.getbyte(index) == 45 # '-'

      # Integer part: 0, or digits that do not start with it
      int_start = index
      index = skip_digits(index)
      if json.getbyte(int_start) == 48 && int_start + 1 < index
        raise JSON::ParserError.new("Leading zero at index #{int_start}")
      end

      # Fractional part
      if json.getbyte(index) == 46 # '.'
        is_float = true
        index = skip_digits(index + 1)
      end

      # Exponent part
      byte = json.getbyte(index)
      if byte == 101 || byte == 69 # 'e', 'E'
        is_float = true
        index += 1
        byte = json.getbyte(index)
        index += 1 if byte == 43 || byte == 45 # '+', '-'
        index = skip_digits(index)
      end

      @index = index
      if is_float
        parse_float(start, index)
      else
        parse_integer(start, index)
      end
    end

    # One digit at least
    def skip_digits(index)
      json = @json
      start = index
      while true
        byte = json.getbyte(index)
        break unless byte && 48 <= byte && byte <= 57 # '0'..'9'
        index += 1
      end
      raise JSON::ParserError.new("Expected a digit at index #{index}") if start == index
      index
    end

    # start/end_index are byte offsets
    def parse_integer(start, end_index)
      json = @json
      result = 0
      is_negative = json.getbyte(start) == 45 # '-'
      start += 1 if is_negative

      i = start
      while i < end_index
        result = result * 10 + (json.getbyte(i).to_i - 48) # '0'.ord is 48
        i += 1
      end

      is_negative ? -result : result
    end

    # start/end_index are byte offsets
    def parse_float(start, end_index)
      @json.byteslice(start, end_index - start).to_s.to_f
    end

  end
end

# to_json, as the json library defines it: the argument is a State or an
# option Hash, or nothing. An object is written as its to_s; the classes
# that JSON has values for are written as those. It lives in a module
# included into Object, as in the json library, so that a module a library
# includes into Object, Hash, Array and the others afterwards comes first
# in the method lookup.
module JSON
  module GeneratorMethods
    def to_json(state = nil, *)
      obj = case self
            when nil, false, true, Integer, Float, String, Array, Hash then self
            else to_s
            end
      JSON.generate(obj, state)
    end
  end
end

class Object
  include JSON::GeneratorMethods
end

module Kernel
  # JSON(string) parses it, as JSON.parse; JSON(object) generates, as
  # JSON.generate
  def JSON(object, opts = nil)
    JSON[object, opts]
  end
end
