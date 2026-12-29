module IoT
  # The local time at a fixed offset from UTC. The methods take epoch seconds.
  #
  #   local = IoT::LocalTime.parse("+09:00")
  #   local.date(now)   # => "2026-12-14"
  #   local.clock(now)  # => "9:05"
  class LocalTime
    DAY = 86400

    # Seconds east of UTC
    attr_reader :offset

    # text: an offset such as "+09:00" or "-03:30"
    def self.parse(text)
      offset = parse_offset(text)
      raise ArgumentError, "the offset must be a quoted text such as \"+09:00\"" if offset.nil?
      new(offset)
    end

    # "+09:00" -> 32400, or nil if the text is not an offset
    def self.parse_offset(text)
      return nil unless text.is_a?(String) && text.length == 6
      sign = text[0]
      return nil unless sign == "+" || sign == "-"
      minutes = parse_hhmm(text[1, 5])
      return nil if minutes.nil?
      sign == "-" ? -minutes * 60 : minutes * 60
    end

    # "09:30" -> 34200 (seconds from midnight), or nil if the text is not a
    # time of day. A YAML parser can read an unquoted 09:30 as an Integer, so
    # an Integer is not a time here.
    def self.parse_time(text)
      minutes = parse_hhmm(text)
      return nil if minutes.nil? || 24 * 60 <= minutes
      minutes * 60
    end

    # "09:30" -> 570, or nil if the text is not HH:MM
    def self.parse_hhmm(text)
      return nil unless text.is_a?(String) && text.length == 5 && text[2] == ":"
      digits = "#{text[0, 2]}#{text[3, 2]}"
      i = 0
      while i < 4
        return nil unless "0123456789".include?(digits[i].to_s)
        i += 1
      end
      minute = digits[2, 2].to_i
      return nil if 59 < minute
      digits[0, 2].to_i * 60 + minute
    end

    def initialize(offset)
      @offset = offset
    end

    # Seconds from the local midnight
    def second_of_day(epoch)
      (epoch + @offset) % DAY
    end

    # Epoch seconds of the local midnight
    def midnight(epoch)
      epoch - second_of_day(epoch)
    end

    def hour(epoch)
      second_of_day(epoch) / 3600
    end

    # "2026-12-14"
    def date(epoch)
      Time.at(epoch + @offset).utc.strftime("%Y-%m-%d")
    end

    # "9:05"
    def clock(epoch)
      second = second_of_day(epoch)
      minute = second / 60 % 60
      "#{second / 3600}:#{minute < 10 ? '0' : ''}#{minute}"
    end
  end
end
