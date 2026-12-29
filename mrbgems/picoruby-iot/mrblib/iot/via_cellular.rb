module IoT
  # A cellular link with a Quectel module (EC21, EC20 or BG96). It needs
  # picoruby-quectel_cellular (and picoruby-uart) in the build config.
  #
  # The three parts use the same module:
  #
  #   uart = UART.new(unit: :RP2040_UART1, txd_pin: 8, rxd_pin: 9, baudrate: 115200)
  #   modem = QuectelCellular::HTTPSClient.new(cacert: "UFS:ca.pem", uart: uart)
  #   link = IoT::CellularLink.new(modem, ca_file: "/home/ca.pem", ca_name: "ca.pem")
  #   time = IoT::CellularTime.new(modem)
  #   client = IoT::CellularHttpClient.new(modem)
  #
  # The module does TLS with the root certificates in its own storage.
  # CellularLink uploads ca_file there as ca_name. Give the same name in the
  # cacert of the modem.
  #
  # The files in this directory have the prefix via_: they load after the
  # base classes, such as Link.
  class CellularLink < Link
    # Seconds between two checks of the context. A check takes the UART.
    CHECK_INTERVAL = 60

    # modem: a QuectelCellular::HTTPSClient
    # ca_file: the root certificates (PEM) on the device, or nil if the
    #   module has them already
    # ca_name: the name of the file in the storage of the module
    def initialize(modem, ca_file: nil, ca_name: "ca.pem")
      @modem = modem
      @ca_file = ca_file
      @ca_name = ca_name
      @connected = false
      @checked_at = nil
    end

    def name
      "cellular"
    end

    def connected?
      now = Machine.uptime_us / 1_000_000
      checked_at = @checked_at
      if checked_at.nil? || CHECK_INTERVAL <= now - checked_at
        @checked_at = now
        @connected = @modem.command("AT+QIACT?", "+QIACT: 1,1,1,", nil, 10)
      end
      @connected
    end

    def connect
      modem = @modem
      modem.check_sim_status
      upload_ca
      modem.configure_and_activate_context
      @checked_at = nil
      connected?
    end

    # The SIM check can take 110 seconds, and the setup 13 commands
    def time_limit
      240
    end

    private

    def upload_ca
      ca_file = @ca_file
      return if ca_file.nil?
      name = @ca_name
      files = @modem.flst("UFS")
      i = 0
      while i < files.size
        return if files[i].to_s.include?(name)
        i += 1
      end
      @modem.fupl(ca_file, "UFS:#{name}")
    end
  end

  # The time from the cellular network (AT+CCLK?). Some networks do not send
  # the time: then the module answers a time near 1980, and Clock#sync does
  # not take it.
  class CellularTime < TimeSource
    def initialize(modem)
      @modem = modem
    end

    def fetch
      modem = @modem
      return nil unless modem.command("AT+CCLK?", "OK", "ERROR", 5)
      log = modem.log.last
      CellularTime.parse(log ? log[:res].to_s : "")
    end

    # '+CCLK: "26/12/14,09:05:05+36"' -> epoch seconds, or nil.
    # The time is local. The last number is the offset in quarters of an hour.
    def self.parse(text)
      start = text.index("+CCLK: \"")
      return nil if start.nil?
      value = text[start + 8, 20].to_s
      return nil unless value.length == 20 && value[2] == "/" && value[8] == ","
      year = 2000 + value[0, 2].to_i
      month = value[3, 2].to_i
      day = value[6, 2].to_i
      second = value[9, 2].to_i * 3600 + value[12, 2].to_i * 60 + value[15, 2].to_i
      quarters = value[18, 2].to_i
      quarters = -quarters if value[17] == "-"
      days_from_civil(year, month, day) * 86400 + second - quarters * 900
    end

    # Days from 1970-01-01 (the algorithm of Howard Hinnant)
    def self.days_from_civil(year, month, day)
      year -= 1 if month <= 2
      era = year / 400
      year_of_era = year - era * 400
      shifted = month <= 2 ? month + 9 : month - 3
      day_of_year = (153 * shifted + 2) / 5 + day - 1
      day_of_era = year_of_era * 365 + year_of_era / 4 - year_of_era / 100 + day_of_year
      era * 146097 + day_of_era - 719468
    end
  end

  # HTTPS through the Quectel module
  class CellularHttpClient < HttpClient
    def initialize(modem)
      @modem = modem
    end

    def post(host, path, body, headers)
      text = @modem.post(host, path, body, headers)
      CellularHttpClient.parse(text.to_s)
    end

    def time_limit
      120
    end

    # The answer of AT+QHTTPREAD with the response header -> [status, body].
    # Raise an error if there is no status line.
    def self.parse(text)
      lines = text.split("\n")
      i = 0
      i += 1 while i < lines.size && !clean(lines[i]).start_with?("HTTP/")
      raise "no HTTP response from the module" if lines.size <= i
      code = clean(lines[i]).split(" ")[1].to_i
      i += 1
      i += 1 while i < lines.size && clean(lines[i]) != ""
      # The body is between the blank line and the OK of the command
      # @type var body: Array[String]
      body = []
      i += 1
      while i < lines.size
        line = clean(lines[i])
        break if line == "OK" || line.start_with?("+QHTTPREAD:")
        body << line
        i += 1
      end
      [code, body.join("\n")]
    end

    # The driver puts "< " before each line that the module sends
    def self.clean(line)
      line = line.to_s
      line = line[2, line.length - 2].to_s if line.start_with?("< ")
      line = line[0, line.length - 1].to_s if line.end_with?("\r")
      line
    end
  end
end
