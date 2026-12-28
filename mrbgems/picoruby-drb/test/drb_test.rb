class DRbTest < Picotest::Test
  # Test object for server
  class TestService
    def hello(name)
      "Hello, #{name}!"
    end

    def add(a, b)
      a + b
    end

    def echo(arg)
      arg
    end

    def raise_error
      raise "test error"
    end
  end

  # DRbError descends from RuntimeError, as CRuby's does
  def test_drb_error_is_a_runtime_error
    assert_equal RuntimeError, DRb::DRbError.superclass
  end

  def test_drb_uri_parsing
    skip "DRbServer is not available on WASM" if wasm?
    uri = "druby://localhost:8787"
    server = DRb::DRbServer.new(uri, TestService.new)
    assert_equal uri, server.uri
  end

  def test_drb_message_format
    # Test Marshal round-trip for individual fields (CRuby-compatible)
    fields = [nil, "hello", 1, "world", nil]
    fields.each do |field|
      data = Marshal.dump(field)
      result = Marshal.load(data)
      assert_equal field, result
    end
  end

  def test_drb_object_creation
    obj = DRb::DRbObject.new("druby://localhost:8787", :test_ref)
    assert_equal "druby://localhost:8787", obj.uri
    assert_equal :test_ref, obj.ref
  end

  def test_drb_object_default_ref
    obj = DRb::DRbObject.new("druby://localhost:8787")
    assert_equal "druby://localhost:8787", obj.uri
    assert_nil obj.ref
  end

  def test_drb_object_equality
    obj1 = DRb::DRbObject.new("druby://localhost:8787", :ref1)
    obj2 = DRb::DRbObject.new("druby://localhost:8787", :ref1)
    obj3 = DRb::DRbObject.new("druby://localhost:8787", :ref2)

    assert_equal obj1, obj2
    assert obj1 != obj3
  end

  class Pipe
    attr_reader :data

    def initialize
      @data = ""
    end

    def write(str)
      @data << str
      str.bytesize
    end
  end

  # The server sends an error in its place, which has to be all there is
  def test_reply_that_cannot_be_dumped_sends_nothing
    skip "mruby/c raises another error" if RUBY_ENGINE == "mruby/c"
    pipe = Pipe.new
    message = DRb::DRbMessage.new(pipe)
    assert_raise(TypeError) { message.send_reply(true, Proc.new {}) }
    assert_equal "", pipe.data
    message.send_reply(false, "x")
    assert_equal false, Marshal.load(pipe.data.byteslice(4, pipe.data.getbyte(3)))
  end

  # The connection of a browser stays open for the next request
  def test_request_that_cannot_be_dumped_sends_nothing
    skip "mruby/c raises another error" if RUBY_ENGINE == "mruby/c"
    pipe = Pipe.new
    message = DRb::DRbMessage.new(pipe)
    assert_raise(TypeError) { message.send_request(nil, :echo, [1, Proc.new {}]) }
    assert_equal "", pipe.data
  end

  def test_request_fields
    pipe = Pipe.new
    DRb::DRbMessage.new(pipe).send_request(:ref, :add, [1, "b"])
    expected = ""
    [:ref, "add", 2, 1, "b", nil].each do |field|
      data = Marshal.dump(field)
      expected << [data.bytesize].pack("N") << data
    end
    assert_equal expected.bytes, pipe.data.bytes
  end
end
