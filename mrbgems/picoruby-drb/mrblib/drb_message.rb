require 'marshal'

module DRb
  class DRbMessage
    def initialize(socket)
      @socket = socket
    end

    # Send a request (CRuby-compatible: each field individually)
    def send_request(ref, msg_id, args, block = nil)
      # all before the first is sent: when an argument cannot be dumped, the
      # connection may carry another request
      fields = [Marshal.dump(ref), Marshal.dump(msg_id.to_s), Marshal.dump(args.length)]
      i = 0
      while i < args.length
        fields << Marshal.dump(args[i])
        i += 1
      end
      fields << Marshal.dump(block)
      i = 0
      while i < fields.size
        send_message(fields[i])
        i += 1
      end
    end

    # Receive a request (CRuby-compatible: each field individually)
    def recv_request
      ref    = Marshal.load(recv_message)
      # @type var msg_id_str: String
      msg_id_str = Marshal.load(recv_message)
      msg_id = msg_id_str.to_sym
      # @type var argc: Integer
      argc   = Marshal.load(recv_message)
      args = [] #: Array[untyped]
      i = 0
      while i < argc
        args << Marshal.load(recv_message)
        i += 1
      end
      # @type var block: Proc?
      block  = Marshal.load(recv_message)
      [ref, msg_id, args, block]
    end

    # Send a reply (CRuby-compatible: success + result individually)
    def send_reply(success, result)
      # both before the first is sent: when the result cannot be dumped, the
      # server sends an error instead
      success_data = Marshal.dump(success)
      result_data = Marshal.dump(result)
      send_message(success_data)
      send_message(result_data)
    end

    # Receive a reply (CRuby-compatible: success + result individually)
    def recv_reply
      # @type var success: bool
      success = Marshal.load(recv_message)
      result  = Marshal.load(recv_message)
      [success, result]
    end

    private

    def send_message(data)
      # Send 4-byte header with message size (big-endian)
      size = data.bytesize
      header = [size].pack('N')
      @socket.write(header)
      @socket.write(data)
    end

    def recv_message
      # Read 4-byte header
      header = @socket.read(4)
      raise DRbConnError, "connection closed" if header.nil? || header.bytesize < 4

      # Parse size (big-endian)
      size = header.unpack('N')[0]
      raise DRbConnError, "invalid message size: #{size}" if size <= 0 || size > 10_000_000

      # Read message data
      data = @socket.read(size)
      raise DRbConnError, "connection closed" if data.nil? || data.bytesize < size

      data
    end
  end
end
