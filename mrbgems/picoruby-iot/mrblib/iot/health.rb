module IoT
  # The counts that show the health of a device in a period, such as a day.
  # to_h gives flat keys, so an application can put them in its own record.
  class Health
    KEYS = ["reboots", "link_down", "send_errors", "errors", "free_block"]

    attr_accessor :reboots      # starts of the program
    attr_accessor :link_down    # losses of the link
    attr_accessor :send_errors  # messages that the receiver did not accept
    attr_accessor :errors       # exceptions in the main task
    attr_reader :free_block     # smallest largest free block in bytes, or nil

    # saved: a Hash from to_h, or nil
    def initialize(saved = nil)
      # @type var empty: Hash[String, untyped]
      empty = {}
      saved = empty unless saved.is_a?(Hash)
      @reboots = saved["reboots"] || 0
      @link_down = saved["link_down"] || 0
      @send_errors = saved["send_errors"] || 0
      @errors = saved["errors"] || 0
      @free_block = saved["free_block"]
    end

    # bytes: the size of the largest free block of the RAM now, or nil
    def add_free_block(bytes)
      return if bytes.nil?
      free_block = @free_block
      @free_block = bytes if free_block.nil? || bytes < free_block
    end

    def to_h
      {
        "reboots" => @reboots,
        "link_down" => @link_down,
        "send_errors" => @send_errors,
        "errors" => @errors,
        "free_block" => @free_block
      }
    end
  end
end
