# A UART of a module that accepts every command. It keeps the commands and
# the data that the driver writes.
class FakeCellularUART
  # This line contains the expected response of each command in the tests
  ACCEPT = "+QIACT: 1,1,1, > CONNECT SEND OK +QHTTPREAD: 0\r\n"

  attr_accessor :line_ending
  attr_reader :commands, :written, :answers

  def initialize
    @commands = []
    @written = []
    @answers = {}
    @queue = []
  end

  # A command in answers gets its lines in parts. Each read of the driver
  # gets one part.
  def puts(cmd)
    @commands << cmd
    @queue = []
    (@answers[cmd] || [ACCEPT]).each do |part|
      @queue << part
      @queue << nil
    end
  end

  def write(data)
    @written << data
  end

  def gets
    @queue.shift
  end
end

class QuectelCellularTest < Picotest::Test
  def setup
    @mock_uart = UART.new(unit: :PICORB_UART_RP2040_UART0, baudrate: 115200)
    @client = QuectelCellular.new(uart: @mock_uart, log_size: 5)
  end

  def teardown
    clear_doubles
  end

  def test_initialize
    assert_equal 5, @client.instance_variable_get(:@log_size)
    assert_equal [], @client.log
    assert_equal "SORACOM.IO", @client.apn
    assert_equal "sora", @client.username
    assert_equal "sora", @client.password
    assert_equal "picoruby", @client.user_agent
    assert_equal "\r", @mock_uart.instance_variable_get(:@line_ending)
  end

  def test_initialize_default_log_size
    mock_uart = UART.new(unit: :PICORB_UART_RP2040_UART0, baudrate: 115200)
    client = QuectelCellular.new(uart: mock_uart)
    assert_equal 10, client.instance_variable_get(:@log_size)
  end

  # The module counts bytes. A UTF-8 character can have 3 bytes.
  def test_https_post_counts_bytes
    uart = FakeCellularUART.new
    client = QuectelCellular::HTTPSClient.new(cacert: "ufs:cacert.pem", uart: uart)
    client.post("example.com", "/a", "\xE3\x81\x82")
    data = uart.written.join
    assert data.include?("Content-Length: 3\r\n")
    assert uart.commands.include?("AT+QHTTPPOST=#{data.bytesize},80,80")
    assert uart.commands.include?("AT+QHTTPURL=21,80")
  end

  # "HTTP/1.1 200 OK" has "OK". The driver must wait for the body and the
  # end of the answer.
  def test_https_post_reads_the_whole_response
    uart = FakeCellularUART.new
    uart.answers["AT+QHTTPREAD=80"] = [
      "CONNECT\r\n",
      "HTTP/1.1 200 OK\r\n",
      "\r\n",
      "{\"sent\":true}\r\n",
      "OK\r\n",
      "\r\n",
      "+QHTTPREAD: 0\r\n"
    ]
    client = QuectelCellular::HTTPSClient.new(cacert: "ufs:cacert.pem", uart: uart)
    res = client.post("example.com", "/a", "x")
    assert res.include?("{\"sent\":true}")
    assert res.include?("+QHTTPREAD: 0")
  end

  def test_https_post_raises_on_a_read_error
    uart = FakeCellularUART.new
    uart.answers["AT+QHTTPREAD=80"] = ["CONNECT\r\n", "OK\r\n", "\r\n", "+QHTTPREAD: 717\r\n"]
    client = QuectelCellular::HTTPSClient.new(cacert: "ufs:cacert.pem", uart: uart)
    assert_raise(RuntimeError) { client.post("example.com", "/a", "x") }
  end

  def test_udp_send_counts_bytes
    uart = FakeCellularUART.new
    client = QuectelCellular::UDPClient.new(uart: uart)
    client.send("example.com", 1234, "\xE3\x81\x82")
    assert uart.commands.include?("AT+QISEND=0,3")
  end

  def test_simple_uart_mock
    stub(@mock_uart).puts { nil }
    @mock_uart.puts("test")
    # If we get here, the stub worked
    assert_true true
  end

#  def test_command_with_immediate_response
#    # Mock UART to simulate immediate OK response
#    stub(@mock_uart).puts { nil }
#    call_count = 0
#    stub(@mock_uart).gets do
#      call_count += 1
#      if call_count == 1
#        "OK\r\n"
#      else
#        nil
#      end
#    end
#
#    result = @client.command("AT", "OK")
#
#    assert_true result
#    assert_equal 1, @client.log.length
#    assert_equal "AT", @client.log.first[:cmd]
#    assert @client.log.first[:res].include?("OK")
#  end
end
