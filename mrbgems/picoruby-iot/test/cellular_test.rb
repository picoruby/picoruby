class IoTCellularTest < Picotest::Test
  def setup
    require "iot"
    require "quectel_cellular"
    @uart = IoTFakeModemUART.new
    @modem = QuectelCellular::HTTPSClient.new(cacert: "UFS:ca.pem", uart: @uart)
  end

  def test_parse_network_time
    # 1797174305 is 2026-12-14 00:05:05 +09:00 (36 quarters of an hour)
    assert_equal(1797174305, IoT::CellularTime.parse("+CCLK: \"26/12/14,00:05:05+36\"\r\nOK"))
    assert_equal(1797174305 + 9 * 3600, IoT::CellularTime.parse("< +CCLK: \"26/12/14,09:05:05+36\""))
    assert_equal(1797174305 + 3600, IoT::CellularTime.parse("+CCLK: \"26/12/14,00:05:05+32\""))
    assert_equal(1797174305 + 12 * 3600, IoT::CellularTime.parse("+CCLK: \"26/12/14,00:05:05-12\""))
    assert_equal(951782400, IoT::CellularTime.parse("+CCLK: \"00/02/29,00:00:00+00\""))
    assert_nil(IoT::CellularTime.parse("ERROR"))
    assert_nil(IoT::CellularTime.parse("+CCLK: \"26/12/14\""))
  end

  def test_fetch_network_time
    @uart.answers["AT+CCLK?"] = "+CCLK: \"26/12/14,00:05:05+36\"\r\nOK\r\n"
    assert_equal(1797174305, IoT::CellularTime.new(@modem).fetch)
  end

  def test_fetch_without_answer
    @uart.answers["AT+CCLK?"] = "ERROR\r\n"
    assert_nil(IoT::CellularTime.new(@modem).fetch)
  end

  def test_parse_http_response
    text = "< CONNECT\r\n< HTTP/1.1 429 Too Many Requests\r\n< Content-Type: application/json\r\n< \r\n" +
      "< {\"message\":\"You have reached your monthly limit.\"}\r\n< OK\r\n"
    code, body = IoT::CellularHttpClient.parse(text)
    assert_equal(429, code)
    assert_equal("{\"message\":\"You have reached your monthly limit.\"}", body)
  end

  def test_parse_without_response
    assert_raise(RuntimeError) { IoT::CellularHttpClient.parse("< ERROR\r\n") }
  end

  def test_post
    @uart.answers["AT+QHTTPREAD=80"] = "CONNECT\r\nHTTP/1.1 200 OK\r\nServer: x\r\n\r\n{}\r\nOK\r\n\r\n+QHTTPREAD: 0\r\n"
    code, body = IoT::CellularHttpClient.new(@modem).post("example.com", "/m", "\xE3\x81\x82", { "A" => "b" })
    assert_equal(200, code)
    assert_equal("{}", body)
    data = @uart.written.join
    assert(data.include?("Content-Length: 3\r\n"))
    assert(data.include?("A: b\r\n"))
  end

  def test_link_connected
    link = IoT::CellularLink.new(@modem)
    assert_equal("cellular", link.name)
    @uart.answers["AT+QIACT?"] = "+QIACT: 1,1,1,\"10.0.0.1\"\r\nOK\r\n"
    assert(link.connected?)
    # The result stays for CHECK_INTERVAL seconds
    @uart.answers["AT+QIACT?"] = "OK\r\n"
    assert(link.connected?)
    assert_equal(1, @uart.count("AT+QIACT?"))
  end

  def test_link_connect_uploads_the_ca
    # QuectelCellular#fupl uses File::Stat. The file system of a board has it.
    skip("this build has no File::Stat") unless File.const_defined?(:Stat)
    # Where picoruby-vfs is built in, ENV is nil
    skip("picoruby-vfs is in this build") if Object.const_defined?(:VFS)
    path = "#{ENV['TMPDIR'] || '/tmp'}/picoruby_iot_ca_#{rand(1_000_000)}.pem"
    File.open(path, "w") { |f| f.write("PEM") }
    @uart.answers["AT+QIACT?"] = "+QIACT: 1,1,1,\"10.0.0.1\"\r\nOK\r\n"
    # Before and after the upload
    @uart.answers["AT+QFLST=\"UFS:\""] = ["OK\r\n", "+QFLST: \"UFS:ca.pem\",3\r\nOK\r\n"]
    link = IoT::CellularLink.new(@modem, ca_file: path)
    assert(link.connect)
    assert(@uart.commands.include?("AT+CPIN?"))
    assert(@uart.commands.include?("AT+QFUPL=\"UFS:ca.pem\",3,80"))
    assert(@uart.commands.include?("AT+QSSLCFG=\"cacert\",1,\"UFS:ca.pem\""))
    File.unlink(path)
  end

  def test_link_connect_keeps_the_uploaded_ca
    @uart.answers["AT+QFLST=\"UFS:\""] = "+QFLST: \"UFS:ca.pem\",3\r\nOK\r\n"
    @uart.answers["AT+QIACT?"] = "+QIACT: 1,1,1,\"10.0.0.1\"\r\nOK\r\n"
    link = IoT::CellularLink.new(@modem, ca_file: "/no/such/file.pem")
    assert(link.connect)
    assert_equal(0, @uart.count_prefix("AT+QFUPL"))
  end
end

# A UART of a Quectel module. It answers "OK" and the usual prompts to each
# command, or the answer that a test gives for the command. An Array gives
# the answers in order.
class IoTFakeModemUART
  ACCEPT = "+QIACT: 1,1,1, > CONNECT SEND OK +CPIN: READY\r\n"

  attr_accessor :line_ending
  attr_reader :answers, :commands, :written

  def initialize
    @answers = {}
    @commands = []
    @written = []
    @response = nil
  end

  def puts(cmd)
    @commands << cmd
    answer = @answers[cmd]
    answer = answer.size == 1 ? answer[0] : answer.shift if answer.is_a?(Array)
    @response = answer || ACCEPT
  end

  def write(data)
    @written << data
  end

  def gets
    response = @response
    @response = nil
    response
  end

  def count(cmd)
    count_prefix(cmd, true)
  end

  # FemtoRuby has no Array#count with a block
  def count_prefix(prefix, exact = false)
    n = 0
    i = 0
    while i < @commands.size
      c = @commands[i]
      n += 1 if exact ? c == prefix : c.start_with?(prefix)
      i += 1
    end
    n
  end
end
