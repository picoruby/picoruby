require "machine"

# Thread (IEEE 802.15.4) networking, via OpenThread.
module OpenThread
  # A RuntimeError, as Network::ConnectTimeout is on CYW43 and ESP32.
  class ConnectTimeout < RuntimeError; end

  ROLES = [:disabled, :detached, :child, :router, :leader]

  # 802.15.4 channels in the 2.4 GHz band.
  CHANNEL_MIN = 11
  CHANNEL_MAX = 26

  def self.init
    __init
  end

  # Install the Active Dataset. tlvs: raw TLV bytes, not hex text.
  def self.configure(network_key: nil, pan_id: nil, channel: nil, tlvs: nil)
    if tlvs
      validate_tlvs!(tlvs)
      __set_dataset_tlvs(tlvs)
      return true
    end
    unless network_key.is_a?(String) && network_key.bytesize == 16
      raise ArgumentError, "network_key must be a 16-byte String"
    end
    if channel && (channel < CHANNEL_MIN || CHANNEL_MAX < channel)
      raise ArgumentError, "channel must be #{CHANNEL_MIN}..#{CHANNEL_MAX}"
    end
    if pan_id && (pan_id < 0 || 0xFFFF < pan_id)
      raise ArgumentError, "pan_id must be 0..0xFFFF"
    end
    __set_dataset(network_key, pan_id || -1, channel || -1)
  end

  # OpenThread accepts unknown TLV types, so check that the runs end
  # exactly on the last byte.
  def self.validate_tlvs!(tlvs)
    unless tlvs.is_a?(String) && !tlvs.empty?
      raise ArgumentError, "tlvs must be a non-empty String of raw bytes"
    end
    i = 0
    size = tlvs.bytesize
    while i < size
      unless i + 2 <= size
        raise ArgumentError, "malformed Active Dataset TLVs (truncated header)"
      end
      len = tlvs.getbyte(i + 1) || 0
      i += 2 + len
    end
    unless i == size
      raise ArgumentError, "malformed Active Dataset TLVs (length overruns by #{i - size})"
    end
    true
  end

  # otThreadSetEnabled fails unless the interface is already up.
  def self.start
    __ip6_enable(true)
    __thread_enable(true)
    true
  end

  def self.stop
    __thread_enable(false)
    __ip6_enable(false)
    true
  end

  def self.role
    ROLES[__role] || :disabled
  end

  def self.attached?
    r = __role
    r != 0 && r != 1     # neither disabled nor detached
  end

  # Returns true once attached, or raises ConnectTimeout.
  def self.wait_attached(timeout_ms: 30_000)
    return true if attached?
    # Not an ivar: on mruby/c a module ivar overwrites the method table.
    queue = __role_queue
    unless queue
      queue = Task::Queue.new
      self.__role_queue = queue
    end
    deadline = timeout_ms
    while 0 < deadline
      started = Machine.board_millis
      popped = queue.pop(false, timeout_ms: deadline)
      __role_event_popped unless popped.nil?
      return true if attached?
      deadline -= (Machine.board_millis - started)
    end
    raise ConnectTimeout, "not attached after #{timeout_ms} ms (role: #{role})"
  end

  # A UDP socket over the Thread mesh, with UDPSocket's methods. Not
  # named UDPSocket: a later `require "socket"` would reopen it.
  class UDP
    # recvfrom(maxlen) -> [data, [af, port, host, host]]
    def recvfrom(maxlen = 512, flags = 0)
      while true
        result = recvfrom_nonblock(maxlen)
        return result if result
        sleep_ms 10
      end
      # Not reached; keeps the declared return type.
      raise IOError, "unreachable"
    end

    def read(maxlen = 512)
      data, _addr = recvfrom(maxlen)
      data
    end
  end
end
