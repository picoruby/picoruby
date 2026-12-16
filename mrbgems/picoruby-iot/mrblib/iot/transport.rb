module IoT
  # Sends an entry of the Outbox to the receiver. A subclass gives deliver.
  class Transport
    # entry: a Hash from Outbox#add
    # Return [result, detail]. result is one of these:
    #   :ok      the receiver accepted the entry
    #   :retry   send the same entry again later, with the same key
    #   :give_up another request cannot succeed
    # detail is a String for a log.
    def deliver(entry)
      raise NotImplementedError, "#{self.class}#deliver is not implemented"
    end

    # The longest time in seconds that deliver can take
    def time_limit
      60
    end
  end

  # Sends an HTTPS POST request. A subclass gives request and can change
  # classify:
  #
  #   class MyTransport < IoT::HttpsTransport
  #     def request(entry)
  #       ["example.com", "/messages", JSON.generate(entry), { "Content-Type" => "application/json" }]
  #     end
  #   end
  #   transport = MyTransport.new(IoT::NetHttpClient.new(ca_file: "/home/ca.pem"))
  class HttpsTransport < Transport
    # client: an HttpClient, such as NetHttpClient or CellularHttpClient
    def initialize(client)
      @client = client
    end

    def deliver(entry)
      host, path, body, headers = request(entry)
      code, response = @client.post(host.to_s, path.to_s, body.to_s, headers || {})
      [classify(code, response), "#{code} #{response}"]
    rescue => e
      # No response: a timeout, a connection error, a certificate error, or
      # an error in request, such as a missing file
      [:retry, e.message]
    end

    # Return [host, path, body, headers] for the entry
    def request(entry)
      raise NotImplementedError, "#{self.class}#request is not implemented"
    end

    # code: the HTTP status (Integer). body: the response body.
    def classify(code, body)
      return :ok if 200 <= code && code <= 299
      # A timeout of the request, the rate limit, and errors of the server
      return :retry if code == 408 || code == 429 || 500 <= code
      :give_up
    end

    def time_limit
      @client.time_limit
    end
  end

  # Sends an HTTP request. A subclass gives post.
  class HttpClient
    # Return [status (Integer), body (String)]. Raise an error if there is no
    # response.
    def post(host, path, body, headers)
      raise NotImplementedError, "#{self.class}#post is not implemented"
    end

    # The longest time in seconds that post can take
    def time_limit
      60
    end
  end

  # HTTPS with Net::HTTP of PicoRuby. It needs picoruby-net-http in the build
  # config.
  class NetHttpClient < HttpClient
    # ca_file: the path of the root certificates (PEM). It must exist:
    #   without it, Net::HTTP does not verify the server.
    # new_http: a Proc that takes the host and returns a Net::HTTP, for a test
    def initialize(ca_file:, port: 443, new_http: nil)
      @ca_file = ca_file
      @port = port
      @new_http = new_http
    end

    def post(host, path, body, headers)
      check_ca
      new_http = @new_http
      # untyped: the RBS of Net::HTTP#post requires a block, but the block
      # is optional in the code
      # @type var http: untyped
      http = new_http ? new_http.call(host) : Net::HTTP.new(host, @port)
      http.use_ssl = true
      http.ca_file = @ca_file
      begin
        response = http.post(path, body, headers)
        result = [response.code.to_i, response.body.to_s] #: [Integer, String]
        result
      ensure
        # Net::HTTP does not close the connection after a request
        http.finish
      end
    end

    def time_limit
      # The default open_timeout and read_timeout of Net::HTTP
      120
    end

    private

    def check_ca
      path = @ca_file
      size = File.exist?(path) ? File.open(path, "r") { |f| f.size } : 0
      raise "#{path} does not exist or is empty" if size == 0
    end
  end
end
