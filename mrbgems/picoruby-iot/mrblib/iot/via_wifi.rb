module IoT
  # A WiFi station. It needs picoruby-network (and picoruby-cyw43 on a
  # Raspberry Pi Pico W) in the build config.
  #
  #   link = IoT::WiFiLink.new(ssid: "my_wifi", password: "secret", country: "JP")
  #
  # On R2P2, IoT::WiFiLink.load reads /etc/network/wifi.yml instead.
  class WiFiLink < Link
    # Network::WiFi.connect_timeout blocks all tasks. The watchdog of RP2040
    # and RP2350 resets after 8.3 seconds, so keep this shorter.
    TIMEOUT = 7
    # Seconds to wait for an IP address after the connection
    ADDRESS_WAIT = 2

    # password: nil for an open network
    # country: a code such as "JP", for the first connection after a reset
    def initialize(ssid:, password:, country: "JP", timeout: TIMEOUT)
      @ssid = ssid
      @password = password
      @country = country
      @timeout = timeout
    end

    # Read the configuration file of R2P2. The password in the file is
    # encrypted with the ID of the board. This needs picoruby-yaml,
    # picoruby-base64 and picoruby-mbedtls in the build config.
    def self.load(path = "/etc/network/wifi.yml")
      # @type var config: untyped
      config = File.open(path, "r") { |f| YAML.load(f.read.to_s) }
      # @type var wifi: untyped
      wifi = config.is_a?(Hash) ? config["wifi"] : nil
      raise ArgumentError, "wifi is missing in #{path}" unless wifi.is_a?(Hash)
      encoded = wifi["encoded_password"]
      password = nil
      if encoded.is_a?(String) && !encoded.empty?
        password = decrypt(Base64.decode64(encoded))
      end
      new(ssid: wifi["ssid"].to_s, password: password, country: config["country_code"].to_s)
    end

    # The same key and IV as /bin/wifi_connect of R2P2
    def self.decrypt(data)
      cipher = MbedTLS::Cipher.new("AES-256-CBC")
      cipher.decrypt
      id = Machine.unique_id
      cipher.key = repeat(id, cipher.key_len)
      cipher.iv = repeat(id, cipher.iv_len)
      cipher.update(data) + cipher.finish
    end

    def self.repeat(text, length)
      (text * (length / text.length + 1))[0, length].to_s
    end

    def name
      "WiFi"
    end

    def connected?
      Network::WiFi.initialized? && Network::WiFi.link_connected?
    end

    def connect
      unless Network::WiFi.initialized?
        return false unless Network::WiFi.init(@country)
      end
      Network::WiFi.enable_sta_mode
      password = @password
      begin
        if password.nil? || password.empty?
          ok = Network::WiFi.connect_timeout(@ssid, "", Network::WiFi::Auth::OPEN, @timeout)
        else
          ok = Network::WiFi.connect_timeout(@ssid, password, Network::WiFi::Auth::WPA2_MIXED_PSK, @timeout)
        end
      rescue Network::ConnectTimeout
        ok = false
      end
      return false unless ok
      wait = ADDRESS_WAIT * 10
      while 0 < wait && !Network::WiFi.link_connected?
        sleep_ms 100
        wait -= 1
      end
      connected?
    end

    def time_limit
      @timeout + ADDRESS_WAIT + 5
    end
  end
end
