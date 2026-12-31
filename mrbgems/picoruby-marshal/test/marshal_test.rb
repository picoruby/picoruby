class MarshalTest < Picotest::Test
  def test_marshal_nil
    data = Marshal.dump(nil)
    result = Marshal.load(data)
    assert_equal nil, result
  end

  def test_marshal_true
    data = Marshal.dump(true)
    result = Marshal.load(data)
    assert_equal true, result
  end

  def test_marshal_false
    data = Marshal.dump(false)
    result = Marshal.load(data)
    assert_equal false, result
  end

  def test_marshal_integer_zero
    data = Marshal.dump(0)
    result = Marshal.load(data)
    assert_equal 0, result
  end

  def test_marshal_integer_positive_small
    data = Marshal.dump(42)
    result = Marshal.load(data)
    assert_equal 42, result
  end

  def test_marshal_integer_negative_small
    data = Marshal.dump(-42)
    result = Marshal.load(data)
    assert_equal(-42, result)
  end

  def test_marshal_integer_256
    data = Marshal.dump(256)
    result = Marshal.load(data)
    assert_equal 256, result
  end

  def test_marshal_integer_large
    data = Marshal.dump(123456)
    result = Marshal.load(data)
    assert_equal 123456, result
  end

  def test_marshal_integer_2byte_utf8_bytes
    # 32960 (0x80C0) encodes as 2-byte LE bytes [0xC0, 0x80], which happen to form
    # a valid UTF-8 2-byte sequence. String#[] in UTF-8 mode reads them as 1 char,
    # causing the position counter to skip the type byte of the next array element.
    data = Marshal.dump([32960, 1])
    result = Marshal.load(data)
    assert_equal [32960, 1], result
  end

  def test_marshal_string_empty
    data = Marshal.dump("")
    result = Marshal.load(data)
    assert_equal "", result
  end

  def test_marshal_string
    data = Marshal.dump("hello")
    result = Marshal.load(data)
    assert_equal "hello", result
  end

  def test_marshal_symbol
    data = Marshal.dump(:test)
    result = Marshal.load(data)
    assert_equal :test, result
  end

  def test_marshal_array_empty
    data = Marshal.dump([])
    result = Marshal.load(data)
    assert_equal [], result
  end

  def test_marshal_array_integers
    data = Marshal.dump([1, 2, 3])
    result = Marshal.load(data)
    assert_equal [1, 2, 3], result
  end

  def test_marshal_array_mixed
    data = Marshal.dump([1, "two", :three])
    result = Marshal.load(data)
    assert_equal [1, "two", :three], result
  end

  def test_marshal_hash_empty
    data = Marshal.dump({})
    result = Marshal.load(data)
    assert_equal({}, result)
  end

  def test_marshal_hash_simple
    data = Marshal.dump({a: 1, b: 2})
    result = Marshal.load(data)
    assert_equal({a: 1, b: 2}, result)
  end

  def test_marshal_nested_array
    data = Marshal.dump([1, [2, 3], 4])
    result = Marshal.load(data)
    assert_equal [1, [2, 3], 4], result
  end

  def test_marshal_nested_hash
    data = Marshal.dump({a: {b: 1}})
    result = Marshal.load(data)
    assert_equal({a: {b: 1}}, result)
  end

  def test_marshal_drb_message_format
    # Simulate dRuby message: [ref, method_id, args, block]
    msg = [123, :call, ["arg1", "arg2"], nil]
    data = Marshal.dump(msg)
    result = Marshal.load(data)
    assert_equal msg, result
  end

  def test_marshal_version_check
    data = "\x04\x08" + "0"  # Valid version + nil
    result = Marshal.load(data)
    assert_equal nil, result
  end

  def test_marshal_invalid_version
    assert_raise(TypeError) do
      Marshal.load("\x05\x08" + "0")  # Wrong major version
    end
  end

  def test_marshal_too_short
    assert_raise(ArgumentError) do
      Marshal.load("\x04")  # Too short
    end
  end

  class Point
    attr_reader :x, :y
    def initialize(x, y)
      @x = x
      @y = y
    end
  end

  class Pair
    attr_reader :a
    def initialize(a)
      @a = a
    end

    def marshal_dump
      [@a, :extra]
    end

    def marshal_load(data)
      @a = data[0]
    end
  end

  class TaggedError < StandardError
    attr_reader :tag
    def initialize(message, tag)
      super(message)
      @tag = tag
    end
  end

  # Objects other than the core values are the mruby VM's: mruby/c has
  # neither Module nor allocate
  def objects?
    Object.const_defined?(:Module) && Point.respond_to?(:allocate)
  end

  def test_marshal_object_dumps_as_class_and_instance_variables
    return unless objects?
    data = Marshal.dump(Point.new(1, "two"))
    point = Marshal.load(data)
    assert_equal Point, point.class
    assert_equal 1, point.x
    assert_equal "two", point.y
  end

  def test_marshal_object_with_marshal_dump
    return unless objects?
    pair = Marshal.load(Marshal.dump(Pair.new([1, 2])))
    assert_equal Pair, pair.class
    assert_equal [1, 2], pair.a
  end

  def test_marshal_exception_keeps_message_backtrace_and_ivars
    return unless objects?
    error = TaggedError.new("broken", :t)
    error.set_backtrace(["a.rb:1"])
    data = Marshal.dump(error)
    loaded = Marshal.load(data)
    assert_equal TaggedError, loaded.class
    assert_equal "broken", loaded.message
    assert_equal ["a.rb:1"], loaded.backtrace
    assert_equal :t, loaded.tag
  end

  def test_marshal_class_and_module
    return unless objects?
    assert_equal Point, Marshal.load(Marshal.dump(Point))
    assert_equal Marshal, Marshal.load(Marshal.dump(Marshal))
  end

  def test_marshal_proc_raises_type_error
    return unless objects?
    assert_raise(TypeError) { Marshal.dump(Proc.new { }) }
  end

  def test_marshal_object_referring_to_itself
    return unless objects?
    point = Point.new(1, nil)
    point.instance_variable_set(:@y, point)
    assert_dump "04086f3a174d61727368616c546573743a3a506f696e74073a07407869063a0740794000", point
    loaded = Marshal.load(Marshal.dump(point))
    assert_true loaded.y.equal?(loaded)
    assert_equal 1, Marshal.load(Marshal.dump(Point.new(1, 2))).x
  end

  # CRuby writes a symbol in full once and as ';' and its index after that
  def test_marshal_load_symlink
    assert_equal [:a, :a], Marshal.load("\x04\x08[\x07:\x06a;\x00")
    assert_raise(ArgumentError) { Marshal.load("\x04\x08[\x07:\x06a;\x06") }
  end

  def test_marshal_load_objects_dumped_by_cruby
    return unless objects?
    data = "\x04\x08[\x07o:\x17MarshalTest::Point\x07:\x07@xi\x06:\x07@yi\x07o;\x00\x07;\x06i\x08;\x07i\x09"
    points = Marshal.load(data)
    assert_equal MarshalTest::Point, points[1].class
    assert_equal 3, points[1].x
    assert_equal 4, points[1].y
  end

  def test_marshal_built_in_without_ivar_state_raises_type_error
    return unless objects?
    assert_raise(TypeError) { Marshal.dump(1..3) }
  end

  def test_marshal_load_class_checks_kind
    return unless objects?
    assert_raise(ArgumentError) { Marshal.load("\x04\x08c\x0cMarshal") }
    assert_raise(ArgumentError) { Marshal.load("\x04\x08m\x0bObject") }
  end

  def test_marshal_object_raises_argument_error_without_objects
    return if objects?
    assert_raise(ArgumentError) { Marshal.dump(Point.new(1, 2)) }
  end

  # Integers of 64 bits on this VM: mruby/c can be built with 32-bit ones
  def wide_ints?
    (2147483647 + 1) > 0
  rescue RangeError
    false
  end

  # The 'i' record, byte for byte as CRuby writes it
  def test_marshal_fixnum_bytes_as_cruby
    assert_equal [4, 8, 105, 4, 255, 255, 255, 63], Marshal.dump(1073741823).bytes
    assert_equal [4, 8, 105, 252, 0, 0, 0, 192], Marshal.dump(-1073741824).bytes
    assert_equal [4, 8, 105, 255, 132], Marshal.dump(-124).bytes
    assert_equal [4, 8, 105, 255, 0], Marshal.dump(-256).bytes
    assert_equal [4, 8, 105, 254, 255, 254], Marshal.dump(-257).bytes
    assert_equal [4, 8, 105, 253, 255, 255, 254], Marshal.dump(-65537).bytes
  end

  def test_marshal_negative_fixnum_boundaries_round_trip
    [-123, -124, -125, -255, -256, -257, -65535, -65536, -65537, -16777216, -16777217, -1073741824].each do |n|
      assert_equal n, Marshal.load(Marshal.dump(n))
    end
  end

  # Beyond 30 bits CRuby writes an 'l' record: a sign, the length in
  # 16-bit words, and the magnitude's bytes, least significant first
  def test_marshal_bignum_bytes_as_cruby
    assert_equal [4, 8, 108, 43, 7, 0, 0, 0, 64], Marshal.dump(1073741824).bytes
    assert_equal [4, 8, 108, 45, 7, 1, 0, 0, 64], Marshal.dump(-1073741825).bytes
    return unless wide_ints?
    assert_equal [4, 8, 108, 43, 8, 0, 0, 0, 0, 1, 0], Marshal.dump(1 << 32).bytes
    assert_equal [4, 8, 108, 43, 9, 255, 255, 255, 255, 255, 255, 255, 127], Marshal.dump((1 << 62) - 1 + (1 << 62)).bytes
    assert_equal [4, 8, 108, 45, 9, 0, 0, 0, 0, 0, 0, 0, 128], Marshal.dump(-(1 << 62) - (1 << 62)).bytes
  end

  def test_marshal_bignum_round_trip
    assert_equal 1073741824, Marshal.load(Marshal.dump(1073741824))
    assert_equal(-1073741825, Marshal.load(Marshal.dump(-1073741825)))
    return unless wide_ints?
    [1 << 31, 1 << 32, 1 << 40, (1 << 62) - 1 + (1 << 62), -(1 << 31) - 1, -(1 << 40), -(1 << 62) - (1 << 62)].each do |n|
      assert_equal n, Marshal.load(Marshal.dump(n))
    end
  end

  def test_marshal_load_bignum_dumped_by_cruby
    return unless wide_ints?
    assert_equal 1 << 40, Marshal.load("\x04\x08l+\x08\x00\x00\x00\x00\x00\x01")
    assert_equal(-(1 << 40), Marshal.load("\x04\x08l-\x08\x00\x00\x00\x00\x00\x01"))
  end

  def test_marshal_load_bignum_beyond_integer_raises_range_error
    assert_raise(RangeError) { Marshal.load("\x04\x08l+\x0A\x00\x00\x00\x00\x00\x00\x00\x00\x01\x00") }
    return unless wide_ints?
    assert_raise(RangeError) { Marshal.load("\x04\x08l+\x09\x00\x00\x00\x00\x00\x00\x00\x80") }
    assert_raise(RangeError) { Marshal.load("\x04\x08l-\x09\x01\x00\x00\x00\x00\x00\x00\x80") }
  end

  def encodings?
    "".respond_to?(:force_encoding)
  end

  # The bytes are those of CRuby's Marshal.dump
  def test_marshal_string_keeps_its_encoding
    return unless encodings?
    utf8 = "\xC3\xA9"
    binary = "\xC3\xA9".b
    assert_equal "\x04\x08I\"\x07\xC3\xA9\x06:\x06ET".b, Marshal.dump(utf8)
    assert_equal "\x04\x08\"\x07\xC3\xA9".b, Marshal.dump(binary)
    loaded = Marshal.load(Marshal.dump([utf8, binary, "a"]))
    assert_equal [utf8, binary, "a"], loaded
    assert_equal ["UTF-8", "ASCII-8BIT", "UTF-8"], loaded.map { |str| str.encoding.to_s }
  end

  def test_marshal_dump_is_binary
    return unless encodings?
    [1, "\xC3\xA9", [:a, nil]].each do |obj|
      assert_equal "ASCII-8BIT", Marshal.dump(obj).encoding.to_s
    end
  end

  # The encoding of what is loaded is not that of the data
  def test_marshal_load_of_data_in_utf8
    return unless encodings?
    data = "\x04\x08[\x08I\"\x07\xC3\xA9\x06:\x06ETf\x081.5\"\x07\xC3\xA9"
    assert_equal ["\xC3\xA9", 1.5, "\xC3\xA9".b], Marshal.load(data)
  end

  class Word
    attr_reader :text
    def initialize(text)
      @text = text
    end

    def _dump(_level)
      @text
    end

    def self._load(str)
      new(str)
    end
  end

  def test_marshal_userdef_keeps_the_encoding
    return unless objects? && encodings?
    data = Marshal.dump(Word.new("\xC3\xA9"))
    assert_equal "\x04\x08Iu:\x16MarshalTest::Word\x07\xC3\xA9\x06:\x06ET".b, data
    assert_equal "\xC3\xA9", Marshal.load(data).text
    assert_equal "\xC3\xA9".b, Marshal.load(Marshal.dump(Word.new("\xC3\xA9".b))).text
  end

  def test_marshal_time_bytes_as_cruby
    return unless objects?
    assert_equal "\x04\x08Iu:\x09Time\x0D \x80\x11\xC0\x00\x00\x00\x00\x06:\x09zoneI\"\x08UTC\x06:\x06EF".b,
                 Marshal.dump(Time.at(0).utc)
    assert_equal "\x04\x08Iu:\x09Time\x0D\xD6\xE9\x1E\x80\x05\x00@5\x07:\x0Boffseti\x02\x90~:\x09zone0".b,
                 Marshal.dump(Time.at(1700000000, 5).getlocal(32400))
  end

  class NamedZone
    def initialize(name) = @name = name
    def utc_to_local(t) = t + 3600
    def name = @name
  end

  def test_marshal_time_with_a_zone_object
    return unless objects?
    head = "\x04\x08Iu:\x09Time\x0D \x80\x11\x80\x00\x00\x00\x00\x07:\x0Boffseti\x02\x10\x0E:\x09zone".b
    assert_equal head + "I\"\x08X/Y\x06:\x06ET".b, Marshal.dump(Time.at(0, in: NamedZone.new("X/Y")))
    assert_equal head + "0".b, Marshal.dump(Time.at(0, in: NamedZone.new(nil)))
  end

  def test_marshal_time_round_trip
    return unless objects?
    [Time.at(0).utc, Time.at(1700000000, 123456).utc, Time.at(-5).utc, Time.at(1700000000, 5),
     Time.at(1700000000).getlocal(32400), Time.at(1700000000).getlocal(-12600)].each do |time|
      loaded = Marshal.load(Marshal.dump(time))
      assert_equal time, loaded
      assert_equal time.usec, loaded.usec
      assert_equal time.utc?, loaded.utc?
      assert_equal time.utc_offset, loaded.utc_offset
    end
    time = Time.at(0).utc
    assert_equal [time, "a", { "at" => time }], Marshal.load(Marshal.dump([time, "a", { "at" => time }]))
  end

  def test_marshal_load_time_dumped_by_cruby
    return unless objects?
    data = "\x04\x08Iu:\x09Time\x0D\xD6\xE9\x1E\xC0@\xE2A5\x09:\x0Dnano_numi\x02\x15\x03:\x0Dnano_deni\x06" \
           ":\x0Dsubmicro\"\x07x\x90:\x09zoneI\"\x08UTC\x06:\x06EF"
    time = Marshal.load(data)
    assert_equal 1700000000, time.to_i
    assert_equal 123456789, time.nsec
    assert_equal true, time.utc?
  end

  # the bytes are CRuby's
  def test_marshal_time_with_nanoseconds
    return unless objects?
    zero = "\x04\x08Iu:\x09Time\x0D\x20\x80\x11\xC0\x00\x00\x00\x00\x09:\x0Dnano_num"
    rest = ":\x09zoneI\"\x08UTC\x06:\x06EF"
    assert_equal (zero + "i\x0A:\x0Dnano_deni\x06:\x0Dsubmicro\"\x07\x00P" + rest).bytes,
                 Marshal.dump(Time.at(0, 5, :nsec).utc).bytes
    assert_equal (zero + "i\x7D:\x0Dnano_deni\x06:\x0Dsubmicro\"\x06\x12" + rest).bytes,
                 Marshal.dump(Time.at(0, 120, :nsec).utc).bytes
    [Time.at(1700000000, 123456789, :nsec).utc, Time.at(-5, 1, :nsec).getlocal(32400)].each do |time|
      s = "s"
      loaded = Marshal.load(Marshal.dump([time, s, s, time]))
      assert_equal [time, s, s, time], loaded
      assert_equal time.nsec, loaded[0].nsec
      assert_equal loaded[1].object_id, loaded[2].object_id
      assert_equal loaded[0].object_id, loaded[3].object_id
    end
  end

  class Same
    def self._load(_str)
      @same ||= new
    end
  end

  class NoLoad
    def _dump(_level)
      ""
    end
  end

  def test_marshal_load_without__load_raises_type_error
    return unless objects?
    data = Marshal.dump(NoLoad.new)
    assert_raise(TypeError) { Marshal.load(data) }
  end

  # CRuby writes an object once and as '@' and its number after that. An
  # object has its number before what is in it.
  def test_marshal_load_links
    a = Marshal.load("\x04\x08[\x08I\"\x06x\x06:\x06ET@\x06[\x06@\x06")
    assert_equal ["x", "x", ["x"]], a
    assert_equal a[0].object_id, a[1].object_id
    assert_equal a[0].object_id, a[2][0].object_id
    assert_equal [{ "x" => "x" }, "x", { "x" => "x" }],
                 Marshal.load("\x04\x08[\x08{\x06I\"\x06x\x06:\x06ETI\"\x06x\x06;\x00T@\x08@\x06")
    assert_equal [1.5, "x", 1.5, "x"], Marshal.load("\x04\x08[\x09f\x081.5I\"\x06x\x06:\x06ET@\x06@\x07")
    a = Marshal.load("\x04\x08[\x06@\x00")
    assert_equal a.object_id, a[0].object_id
    assert_raise(ArgumentError) { Marshal.load("\x04\x08[\x06@\x06") }
    assert_raise(ArgumentError) { Marshal.load("\x04\x08[\x06@\xFA") }
  end

  def test_marshal_load_link_after_a_wide_integer
    return unless wide_ints?
    n = 1 << 40
    assert_equal [n, "x", n, "x"],
                 Marshal.load("\x04\x08[\x09l+\x08\x00\x00\x00\x00\x00\x01I\"\x06x\x06:\x06ET@\x06@\x07")
  end

  def load_hex(hex)
    Marshal.load([hex].pack("H*"))
  end

  # What each kind of object counts for, as CRuby dumped them
  def test_marshal_load_links_to_objects
    return unless objects?
    a = load_hex("04085b076f3a174d61727368616c546573743a3a506f696e74073a07407849220678063a0645543a07407940064007")
    assert_equal "x", a[0].x
    assert_true a[0].y.equal?(a[0])
    assert_true a[1].equal?(a[0].x)
    a = load_hex("04085b09553a164d61727368616c546573743a3a506169725b0749220671063a0645543a0a657874726149220678063b065440094006")
    assert_equal ["q", "x", "x"], [a[0].a, a[1], a[2]]
    assert_true a[3].equal?(a[0])
    a = load_hex("04085b0949753a164d61727368616c546573743a3a576f72640677063a06455449220678063b065440074006")
    assert_equal ["w", "x", "x"], [a[0].text, a[1], a[2]]
    assert_true a[3].equal?(a[0])
    a = load_hex("04085b096f3a1d4d61727368616c546573743a3a5461676765644572726f72083a096d6573674922066d063a0645543a076274303a09407461673a067449220678063b075440064008")
    assert_equal ["m", "x", "x"], [a[0].message, a[1], a[3]]
    assert_true a[2].equal?(a[0])
    assert_equal [String, "x", String, Kernel, "x", Kernel], load_hex("04085b0b630b537472696e6749220678063a06455440066d0b4b65726e656c40074008")
    assert_equal [Time.at(0).utc, "x", Time.at(0).utc, "x"], load_hex("04085b0949753a0954696d650d208011c000000000063a097a6f6e65492208555443063a06454649220678063b075440074008")
    assert_equal [Time.at(0).utc, Time.at(1).utc], load_hex("04085b0749753a0954696d650d208011c000000000063a097a6f6e65492208555443063a06454649753b000d208011c000001000063b064006")
  end

  # Years the 8 bytes cannot hold: before 1900 and after 67435
  def test_marshal_time_far_years
    return unless objects?
    [[1800, "040849753a0954696d650f600400c0000000000664063a097a6f6e65492208555443063a064546"],
     [70000, "040849753a0954696d651060c4ffff0000000007050a063a097a6f6e65492208555443063a064546"]].each do |year, hex|
      time = Time.utc(year, 2, 3)
      assert_equal time, load_hex(hex)
      assert_equal [hex], Marshal.dump(time).unpack("H*")
    end
    [1899, 1900, 67435, 67436].each do |year|
      assert_equal year, Marshal.load(Marshal.dump(Time.utc(year, 2, 3))).year
    end
  end

  # utc alone does not make a class a Time
  class NotTime
    def self.utc(*_args)
      :not_a_time
    end

    def _dump(_level)
      " \x80\x11\xC0\x00\x00\x00\x00"
    end
  end

  def test_marshal_load_time_classes_only
    return unless objects?
    data = Marshal.dump(NotTime.new)
    assert_raise(TypeError) { Marshal.load(data) }
    MarshalTest.const_set(:SubTime, Class.new(Time))     # no Time on mruby/c
    loaded = Marshal.load(Marshal.dump(SubTime.at(5)))
    assert_equal SubTime, loaded.class
    assert_equal 5, loaded.to_i
  end

  def test_marshal_time_keeps_its_instance_variables
    return unless objects?
    time = Time.at(0).utc
    time.instance_variable_set(:@a, 1)
    time.instance_variable_set(:@b, "s")
    data = Marshal.dump(time)
    head = "\x04\x08Iu:\x09Time\x0D \x80\x11\xC0\x00\x00\x00\x00\x08:\x07@ai\x06:\x07@bI\"\x06s\x06:\x06ET".b
    assert_equal head, data.byteslice(0, head.bytesize)
    loaded = Marshal.load(data)
    assert_equal time, loaded
    assert_equal [:@a, :@b], loaded.instance_variables
    assert_equal "s", loaded.instance_variable_get(:@b)
    time = Time.at(0).getlocal(32400)
    time.instance_variable_set(:@a, 1)
    loaded = Marshal.load(Marshal.dump(time))
    assert_equal 32400, loaded.utc_offset
    assert_equal 1, loaded.instance_variable_get(:@a)
    time.instance_variable_set(:@a, [time])
    assert_raise(ArgumentError) { Marshal.dump(time) }
  end

  def test_marshal_load_negative_length
    ["f\xFA", "\"\xFA", ":\xFA", "[\xFA", "{\xFA", "l+\xFA"].each do |record|
      assert_raise(ArgumentError) { Marshal.load("\x04\x08" + record) }
    end
  end

  class Zone
    def utc_to_local(time) = raise("called")
  end

  # CRuby takes local time then
  def test_marshal_load_time_with_an_unusable_offset
    return unless objects?
    local = Time.at(0).utc_offset
    head = "\x04\x08Iu:\x09Time\x0D\x20\x80\x11\x80\x00\x00\x00\x00\x06:\x0Boffset"
    { "o:\x16MarshalTest::Zone\x00" => local, "\"\x0B+09:00" => local, "T" => local, "0" => local,
      "i\x03\x80\x51\x01" => local, "i\x02\x10\x0E" => 3600,
      "f\x093600" => 3600 }.each do |offset, expected|
      time = Marshal.load((head + offset).b)
      assert_equal 0, time.to_i
      assert_equal expected, time.utc_offset
    end
  end

  class Tagged
    attr_reader :tag

    def initialize(tag)
      @tag = tag
    end

    def self._load(str) = new(str.instance_variable_get(:@tag))
  end

  def test_marshal_load_gives_the_payload_its_instance_variables
    return unless objects?
    data = "\x04\x08Iu:\x18MarshalTest::Tagged\x06a\x06:\x09@tagi\x06".b
    assert_equal 1, Marshal.load(data).tag
  end

  # The bytes of hex, which CRuby's Marshal.dump gives for obj
  def assert_dump(hex, obj)
    bytes = [] #: Array[Integer]
    i = 0
    while i < hex.size
      bytes << hex[i, 2].to_i(16)   # the pack of mruby/c has no H
      i += 2
    end
    assert_equal bytes, Marshal.dump(obj).bytes
  end

  # An Array or a Hash is written once, and as '@' and its number after that
  def test_marshal_dump_links
    a = [0, 0]
    b = [a, a]
    assert_dump "04085b075b075b076900690040074006", [b, b]
    shared = [1]
    assert_dump "04085b085b0669067b063a066140064006", [shared, { a: shared }, shared]
    loaded = Marshal.load(Marshal.dump([shared, { a: shared }, shared]))
    assert_equal [[1], { a: [1] }, [1]], loaded
    assert_equal loaded[0].object_id, loaded[2].object_id
    assert_equal loaded[0].object_id, loaded[1][:a].object_id
  end

  # A String is written once as well. An equal one is another object.
  def test_marshal_dump_links_to_strings
    word = "ab"
    loaded = Marshal.load(Marshal.dump([word, 1, { a: word }, "ab", word]))
    assert_equal ["ab", 1, { a: "ab" }, "ab", "ab"], loaded
    assert_equal loaded[0].object_id, loaded[2][:a].object_id
    assert_equal loaded[0].object_id, loaded[4].object_id
    assert_true loaded[0].object_id != loaded[3].object_id
    return unless encodings?
    assert_dump "04085b084922076162063a06455440065b064006", [word, word, [word]]
    bytes = "\xff".b
    assert_dump "04085b072206ff4006", [bytes, bytes]
  end

  def test_marshal_dump_of_a_container_in_itself
    array = []
    array << array
    assert_dump "04085b064000", array
    array = [1]
    array << [array]
    assert_dump "04085b0769065b064000", array
    hash = {}
    hash[:a] = { b: hash }
    assert_dump "04087b063a06617b063a06624000", hash
    loaded = Marshal.load(Marshal.dump(array))
    assert_equal loaded.object_id, loaded[1][0].object_id
  end

  # Without the links, each level would be twice as long as the one in it.
  # 8 levels, as mruby/c has a small stack for the levels of nesting.
  def test_marshal_dump_of_shared_levels_stays_small
    level = [0, 0]
    i = 0
    while i < 8
      level = [level, level]
      i += 1
    end
    assert_equal 2 + 6 + 8 * 4, Marshal.dump(level).bytesize
  end

  # What a link counts over, as a loader does: a Float, a wide Integer and
  # a String have a number too
  def test_marshal_dump_link_numbers
    shared = [1]
    assert_dump "04085b086608322e355b0669064007", [2.5, shared, shared]
    assert_dump "04085b086c2b080000000000015b0669064007", [1 << 40, shared, shared] if wide_ints?
    loaded = Marshal.load(Marshal.dump(["x", shared, 1.5, "y", shared]))
    assert_equal ["x", [1], 1.5, "y", [1]], loaded
    assert_equal loaded[1].object_id, loaded[4].object_id
  end

  def test_marshal_dump_links_to_objects
    return unless objects?
    shared = [1]
    point = Point.new(1.5, nil)
    assert_dump "04085b096f3a174d61727368616c546573743a3a506f696e74073a0740786608312e353a074079306608322e3540065b064006",
                [point, 2.5, point, [point]]
    pair = Pair.new([1])
    assert_dump "04085b08553a164d61727368616c546573743a3a506169725b075b0669063a0a657874726140065b064006",
                [pair, pair, [pair]]
    assert_dump "04085b08630b537472696e675b0669064007", [String, shared, shared]
    return unless encodings?
    # what _load makes, and a Time, have their numbers after their variables
    word = Word.new("w".b)
    assert_dump "04085b09753a164d61727368616c546573743a3a576f726406775b06690640064007", [word, shared, word, shared]
    time = Time.at(0).utc
    assert_dump "04085b0949753a0954696d650d208011c000000000063a097a6f6e65492208555443063a0645465b066608322e3540075b064007",
                [time, [2.5], time, [time]]
    time = Time.at(0).getlocal(32400)
    loaded = Marshal.load(Marshal.dump([time, shared, time, shared]))
    assert_true loaded[0].equal?(loaded[2])
    assert_true loaded[1].equal?(loaded[3])
    assert_equal [time, 32400], [loaded[0], loaded[0].utc_offset]
  end

  # A name beyond ASCII has its encoding, as a String has
  def test_marshal_symbol_beyond_ascii
    return unless encodings?
    assert_dump "0408493a07c3a9063a064554", :"\u00e9"
    assert_dump "04087b06493a07c3a9063a0645546906", { "\u00e9": 1 }
    assert_dump "04083a0661", :a
    loaded = Marshal.load(Marshal.dump([:"\u00e9", :a, :"\u00e9", "x", :a]))
    assert_equal [:"\u00e9", :a, :"\u00e9", "x", :a], loaded
  end

  # CRuby gives a Time no state from an 'o' record
  def test_marshal_load_time_as_a_plain_object_raises
    return unless objects?
    assert_raise(ArgumentError) { Marshal.load("\x04\x08o:\x09Time\x00") }
  end

  # Dumps the Array it is in, once, while that is being dumped
  class DumpsAgain
    attr_accessor :array

    def _dump(_level)
      array = @array
      return "x" unless array
      @array = nil
      Marshal.dump(array)
    end

    def self._load(_str) = new
  end

  # Another dump of an object that is being dumped, as a task may start one
  def test_marshal_dump_inside_a_dump
    return unless objects?
    again = DumpsAgain.new
    again.array = [again, [1]]
    loaded = Marshal.load(Marshal.dump(again.array))
    assert_equal [DumpsAgain, [1]], [loaded[0].class, loaded[1]]
  end

  # Keeps what is written to it
  class Written
    attr_reader :parts

    def initialize
      @parts = []
    end

    def write(str)
      @parts << str
      str.bytesize
    end
  end

  def test_marshal_dump_to_an_io
    io = Written.new
    assert_equal io, Marshal.dump([1, "a"], io)
    assert_equal [Marshal.dump([1, "a"])], io.parts
  end

  def test_marshal_dump_to_what_cannot_write
    assert_raise(TypeError) { Marshal.dump(1, "x") }
    assert_raise(TypeError) { Marshal.dump(1, 10) }
  end

  # A dump that fails writes nothing
  def test_marshal_dump_to_an_io_of_what_cannot_be_dumped
    io = Written.new
    raised = false
    begin
      Marshal.dump([1, Proc.new {}], io)
    rescue TypeError, ArgumentError   # ArgumentError on mruby/c
      raised = true
    end
    assert_true raised
    assert_equal [], io.parts
  end

  # An IO that gives at most two bytes at a time, as a socket may
  class Readable
    def initialize(bytes)
      @bytes = bytes
      @pos = 0
    end
    attr_reader :pos

    def getbyte
      @pos += 1
      @bytes.getbyte(@pos - 1)
    end

    def read(size)
      return nil if @bytes.bytesize <= @pos
      str = @bytes.byteslice(@pos, 2 < size ? 2 : size)
      @pos += str.bytesize
      str
    end
  end

  # One load reads one object, and leaves what follows it in the IO
  def test_marshal_load_from_an_io
    values = [nil, 1, 300, -70000, 1.5, "abc", :sym, [1, ["a", "a"], nil], {"k" => :v, 2 => [true]},
              "\u3042", 1 << 30, [], ""]
    bytes = ""
    ends = []
    values.each do |value|
      bytes << Marshal.dump(value)
      ends << bytes.bytesize
    end
    io = Readable.new(bytes)
    values.each_with_index do |value, i|
      assert_equal value, Marshal.load(io)
      assert_equal ends[i], io.pos
    end
    assert_raise(EOFError) { Marshal.load(io) }
  end

  def test_marshal_load_from_an_io_cut_short
    bytes = Marshal.dump(["abc", 300])
    assert_raise(EOFError) { Marshal.load(Readable.new(bytes.byteslice(0, 1))) }
    assert_raise(EOFError) { Marshal.load(Readable.new(bytes.byteslice(0, 7))) }
    assert_raise(EOFError) { Marshal.load(Readable.new(bytes.byteslice(0, bytes.bytesize - 1))) }
  end

  def test_marshal_load_from_what_cannot_read
    assert_raise(TypeError) { Marshal.load(nil) }
    assert_raise(TypeError) { Marshal.load(1) }
  end

  # What a proc of load is called with, and the result of the load
  def load_seen(bytes)
    seen = []
    result = Marshal.load(bytes, Proc.new { |obj| seen << obj; obj })
    [seen, result]
  end

  def test_marshal_load_calls_the_proc_with_each_object
    # [1, "a", nil, 2.5, {:k => [true]}], the String binary
    seen, result = load_seen("\x04\x08[\x0ai\x06\"\x06a0f\x082.5{\x06:\x06k[\x06T")
    assert_equal([1, "a", nil, 2.5, {:k => [true]}], result)
    assert_equal([1, "a", nil, 2.5, :k, true, [true], {:k => [true]}, result], seen)
    assert_equal([[nil], nil], load_seen(Marshal.dump(nil)))
  end

  def test_marshal_load_proc_and_what_is_read_again
    # [:a, :a], the second a link: once, as in CRuby
    seen, result = load_seen("\x04\x08[\x07:\x06a;\x00")
    assert_equal([:a, [:a, :a]], seen)
    # [2.5, 2.5], the second a link: at both
    seen, result = load_seen("\x04\x08[\x07f\x082.5@\x06")
    assert_equal([2.5, 2.5, [2.5, 2.5]], seen)
    # an Array in itself: once, when it is whole
    count = 0
    ary = Marshal.load("\x04\x08[\x07@\x00i\x06", Proc.new { |obj| count += 1; obj })
    assert_equal(2, count)
    assert_equal(1, ary[1])
    assert_equal(ary.object_id, ary[0].object_id)
  end

  def test_marshal_load_takes_what_the_proc_returns
    times = Proc.new { |obj| obj.is_a?(Integer) ? obj * 10 : obj }
    assert_equal([10, [20], {30 => 40}], Marshal.load(Marshal.dump([1, [2], {3 => 4}]), times))
    bang = Proc.new { |obj| obj.is_a?(String) ? obj + "!" : obj }
    str = "a"
    assert_equal(["a!", "a!"], Marshal.load(Marshal.dump([str, str]), bang))
    assert_nil(Marshal.load(Marshal.dump([1]), Proc.new { |obj| nil }))
    assert_equal([1], Marshal.load(Marshal.dump([1]), nil))
  end

  def test_marshal_load_proc_from_an_io
    bytes = Marshal.dump([1, "a"])
    io = Readable.new(bytes + Marshal.dump(2))
    times = Proc.new { |obj| obj.is_a?(Integer) ? obj * 10 : obj }
    assert_equal([10, "a"], Marshal.load(io, times))
    assert_equal(bytes.bytesize, io.pos)
    assert_equal(20, Marshal.load(io, times))
  end

  def test_marshal_load_proc_cut_short
    keep = Proc.new { |obj| obj }
    assert_raise(ArgumentError) { Marshal.load("\x04", keep) }
    assert_raise(ArgumentError) { Marshal.load("\x04\x08[\x07i\x06", keep) }
  end

  def test_marshal_load_freeze
    value = ["a", {"k" => ["v"]}, :s, 1.5, nil]
    loaded = Marshal.load(Marshal.dump(value), freeze: true)
    assert_equal(value, loaded)
    skip "no freeze on this VM" unless loaded.respond_to?(:freeze)
    [loaded, loaded[0], loaded[1], loaded[1]["k"], loaded[1]["k"][0]].each do |obj|
      assert_true(obj.frozen?)
    end
    seen = []
    result = Marshal.load(Marshal.dump(["a"]), Proc.new { |obj| seen << obj.frozen?; obj.dup }, freeze: true)
    assert_false(seen.include?(false))
    assert_false(result.frozen?)
    assert_false(Marshal.load(Marshal.dump(["a"]), freeze: false).frozen?)
    assert_false(Marshal.load(Marshal.dump(["a"]))[0].frozen?)
  end

  def test_marshal_load_proc_and_freeze_of_objects
    skip "no allocate on this VM" unless Object.respond_to?(:allocate)
    seen, result = load_seen(Marshal.dump(Point.new(1, 2)))
    assert_equal([1, 2, result], seen)
    seen, result = load_seen(Marshal.dump(Pair.new(1)))
    assert_equal([1, :extra, [1, :extra], result], seen)
    word = Marshal.load(Marshal.dump([Word.new("w"), Point]), freeze: true)
    assert_true(word[0].frozen?)
    assert_false(Point.frozen?)
    point = Marshal.load(Marshal.dump(Point.new("x", 2)), freeze: true)
    assert_true(point.frozen?)
    assert_true(point.x.frozen?)
  end

  # An object that _load makes has its number after its instance variables,
  # and a link to it calls the proc again
  def test_marshal_load_proc_and_a_link_to_what_load_made
    count = 0
    number = Proc.new { |obj| obj.is_a?(Word) ? count += 1 : obj }
    # [word, a link to it], where word has an instance variable [0]
    ivar = ":\x07@v[\x06i\x00"
    name = "u:#{(Word.to_s.bytesize + 5).chr}#{Word}\x06w"
    assert_equal([1, 2], Marshal.load("\x04\x08[\x07I#{name}\x06#{ivar}@\x07", number))
    count = 0
    assert_equal([1, 2], Marshal.load("\x04\x08[\x07II#{name}\x06#{ivar}\x00@\x07", number))
    count = 0
    assert_equal([1, 2], Marshal.load("\x04\x08[\x07II#{name}\x06#{ivar}\x06:\x07@w[\x00@\x07", number))
  end

  # [same, a link to it], with another record of the same object in the
  # instance variable of an outer 'I'
  def test_marshal_load_proc_and_one_object_made_twice
    skip "no instance variable of a class on this VM" if RUBY_ENGINE == "mruby/c"
    count = 0
    number = Proc.new { |obj| obj.is_a?(Same) ? count += 1 : obj }
    name = ":#{(Same.to_s.bytesize + 5).chr}#{Same}"
    assert_equal([2, 3], Marshal.load("\x04\x08[\x07IIu#{name}\x06w\x00\x06:\x07@wu;\x00\x06w@\x06", number))
  end
end
