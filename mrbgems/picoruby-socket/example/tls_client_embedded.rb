require 'socket'

# TLS client example for embedded platforms (RP2040, ESP32)
# This example shows how to use CA certificates on embedded systems

HOST = 'api.example.com'
PORT = 443
# PEM file of the CA that signs the certificate of HOST
CA_FILE = '/etc/ssl/ca.pem'

puts "TLS client for embedded platforms"
puts "Connecting to #{HOST}:#{PORT}..."

begin
  # Create SSL context
  ctx = SSLContext.new

  # ca_file= reads the whole file into RAM.
  # Use a file that contains only the necessary CA certificates.
  # On RP2040 and RP2350, VERIFY_PEER does not verify the server
  # certificate when no CA certificate is set.
  ctx.ca_file = CA_FILE
  ctx.verify_mode = SSLContext::VERIFY_PEER

  # For a test without certificate verification, replace the two lines above:
  # ctx.verify_mode = SSLContext::VERIFY_NONE

  # Create TCP connection
  tcp_sock = TCPSocket.new(HOST, PORT)
  puts "TCP connected"

  # Upgrade to TLS
  ssl_sock = SSLSocket.new(tcp_sock, ctx)
  ssl_sock.connect
  puts "TLS handshake complete"

  # Send request
  request = "GET /api/v1/status HTTP/1.1\r\n"
  request += "Host: #{HOST}\r\n"
  request += "User-Agent: PicoRuby-TLS/1.0\r\n"
  request += "Accept: application/json\r\n"
  request += "Connection: close\r\n"
  request += "\r\n"

  bytes_sent = ssl_sock.write(request)
  puts "Sent #{bytes_sent} bytes"

  # Read response headers
  response = ""
  5.times do
    begin
      chunk = ssl_sock.readpartial(512)
    rescue EOFError
      break
    end
    response += chunk
    break if response.include?("\r\n\r\n")
  end

  # Parse and display response
  lines = response.split("\r\n")
  puts "Status: #{lines[0]}"
  puts "Body preview: #{response.split("\r\n\r\n")[1]&.slice(0, 100)}"

  ssl_sock.close
  puts "Connection closed"

rescue => e
  puts "Error: #{e.class}: #{e.message}"
end
