class IoTTransportTest < Picotest::Test
  def setup
    require "iot"
    @ca = nil
  end

  def teardown
    clear_doubles
    ca = @ca
    File.unlink(ca) if ca && File.exist?(ca)
  end

  # Where picoruby-vfs is built in, its File stands for mruby-io's only in
  # part, and ENV is nil. The tests of the file system go on the builds
  # without it.
  def make_ca_path
    skip("picoruby-vfs is in this build") if Object.const_defined?(:VFS)
    @ca = "#{ENV['TMPDIR'] || '/tmp'}/picoruby_iot_ca_#{rand(1_000_000)}.pem"
  end

  def entry
    { "key" => "k1", "text" => "hello" }
  end

  # An HttpsTransport with the request that a subclass gives
  def echo_transport(client)
    transport = IoT::HttpsTransport.new(client)
    stub(transport).request { ["example.com", "/m", "hello", { "Idempotency-Key" => "k1" }] }
    transport
  end

  def test_interfaces
    assert_raise(AbstractMethodError) { IoT::Transport.new.deliver(entry) }
    assert_raise(AbstractMethodError) { IoT::HttpClient.new.post("h", "/", "", {}) }
    assert_raise(AbstractMethodError) { IoT::TimeSource.new.fetch }
    assert_raise(AbstractMethodError) { IoT::HttpsTransport.new(IoT::HttpClient.new).request(entry) }
    assert_equal(60, IoT::Transport.new.time_limit)
  end

  def test_https_transport_sends_the_request
    client = IoTFakeHttpClient.new([200, "{}"])
    transport = echo_transport(client)
    result, detail = transport.deliver(entry)
    assert_equal(:ok, result)
    assert_equal("200 {}", detail)
    assert_equal(["example.com", "/m", "hello", { "Idempotency-Key" => "k1" }], client.requests[0])
    assert_equal(33, transport.time_limit)
  end

  def test_https_transport_results
    [
      [200, :ok], [204, :ok], [400, :give_up], [401, :give_up], [404, :give_up],
      [408, :retry], [429, :retry], [500, :retry], [503, :retry]
    ].each do |code, expected|
      result, _detail = echo_transport(IoTFakeHttpClient.new([code, ""])).deliver(entry)
      assert_equal(expected, result)
    end
  end

  def test_https_transport_without_response
    result, detail = echo_transport(IoTFakeHttpClient.new(:error)).deliver(entry)
    assert_equal(:retry, result)
    assert_equal("no response", detail)
  end

  def test_net_http_client
    ca = make_ca_path
    File.open(ca, "w") { |f| f.write("PEM") }
    http = IoTFakeNetHttp.new
    client = IoT::NetHttpClient.new(ca_file: ca, new_http: Proc.new { |host| http.host = host; http })
    code, body = client.post("example.com", "/m", "data", { "A" => "b" })
    assert_equal(201, code)
    assert_equal("created", body)
    assert_equal("example.com", http.host)
    assert(http.use_ssl)
    assert_equal(ca, http.ca_file)
    assert_equal(["/m", "data", { "A" => "b" }], http.posted)
    assert(http.finished)
  end

  def test_net_http_client_closes_after_an_error
    ca = make_ca_path
    File.open(ca, "w") { |f| f.write("PEM") }
    http = IoTFakeNetHttp.new
    http.error = true
    client = IoT::NetHttpClient.new(ca_file: ca, new_http: Proc.new { |host| http })
    assert_raise(RuntimeError) { client.post("example.com", "/m", "data", {}) }
    assert(http.finished)
  end

  def test_net_http_client_needs_the_ca_file
    ca = make_ca_path
    http = IoTFakeNetHttp.new
    client = IoT::NetHttpClient.new(ca_file: ca, new_http: Proc.new { |host| http })
    assert_raise(RuntimeError) { client.post("example.com", "/m", "data", {}) }
    File.open(ca, "w") { |f| f.write("") }
    assert_raise(RuntimeError) { client.post("example.com", "/m", "data", {}) }
    assert_nil(http.posted)
  end
end

class IoTFakeHttpClient
  attr_reader :requests

  # response: [code, body], or :error for no response
  def initialize(response)
    @response = response
    @requests = []
  end

  def post(host, path, body, headers)
    @requests << [host, path, body, headers]
    raise "no response" if @response == :error
    @response
  end

  def time_limit
    33
  end
end

class IoTFakeNetHttp
  attr_accessor :host, :use_ssl, :ca_file, :error
  attr_reader :posted, :finished

  def post(path, body, headers)
    @posted = [path, body, headers]
    raise "connection reset" if @error
    IoTFakeResponse.new
  end

  def finish
    @finished = true
  end
end

class IoTFakeResponse
  def code
    "201"
  end

  def body
    "created"
  end
end
