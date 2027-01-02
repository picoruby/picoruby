# Date._parse, Date.parse and the families of iso8601 and rfc2822, and
# Date._strptime and Date.strptime, for the formats listed in README.md
class Date
  # ---- zones ----

  # in hours, the names CRuby knows
  ZONE_HOURS = {
    "UTC" => 0, "UT" => 0, "GMT" => 0, "WET" => 0,
    "EST" => -5, "EDT" => -4, "CST" => -6, "CDT" => -5, "MST" => -7, "MDT" => -6,
    "PST" => -8, "PDT" => -7, "AKST" => -9, "AKDT" => -8, "HST" => -10,
    "AST" => -4, "ADT" => -3, "NST" => -2.5, "NDT" => -1.5,
    "BRT" => -3, "ART" => -3, "CLT" => -4,
    "BST" => 1, "WEST" => 1, "CET" => 1, "CEST" => 2, "MET" => 1, "MEST" => 2,
    "EET" => 2, "EEST" => 3, "MSK" => 3, "SAST" => 2, "EAT" => 3, "WAT" => 1, "CAT" => 2,
    "GST" => 10, "PKT" => 5, "IST" => 5.5, "ICT" => 7, "WIB" => 7,
    "HKT" => 8, "SGT" => 8, "PHT" => 8, "AWST" => 8, "JST" => 9, "KST" => 9,
    "ACST" => 9.5, "ACDT" => 10.5, "AEST" => 10, "AEDT" => 11, "NZST" => 12, "NZDT" => 13
  }

  # the military letters in the order of their hours from -12; J is none
  ZONE_LETTERS = "YXWVUTSRQPONZABCDEFGHIKLM"

  # The offset of a zone in seconds: a name, "+9", "+0900", "+09:00:30",
  # "+9.5" or one of these after UTC or GMT. nil when there is none.
  def self.__zone_to_offset(zone)
    z = zone.upcase
    if z.end_with?(" DST")
      off = __zone_to_offset(z[0, z.size - 4].to_s)
      return off && off + 3600
    end
    return (ZONE_HOURS[z] * 3600).to_i if ZONE_HOURS.key?(z)
    if z.size == 1
      i = ZONE_LETTERS.index(z)
      return i && (i - 12) * 3600
    end
    m = /\A(?:GMT|UTC)?([-+])(\d+)(?::(\d+)(?::(\d+))?|[.,](\d+))?\z/.match(z) or return nil
    h = m[2].to_s
    min = 0
    sec = 0
    if m[3]
      min = m[3].to_i
      sec = m[4].to_i
      return nil if 23 < h.to_i || 59 < min || 59 < sec
    elsif m[5]
      # decimals of an hour
      frac = m[5].to_s
      frac = frac[0, 7].to_s
      sec = Rational(frac.to_i * 3600, 10**frac.size).round
    elsif 2 < h.size
      n = 2 - h.size % 2
      min = h[n, 2].to_i
      sec = h[n + 2, 2].to_i
      h = h[0, n].to_s
    end
    off = h.to_i * 3600 + min * 60 + sec
    m[1] == "-" ? -off : off
  end

  # ---- the parts of a Hash ----

  # the month or the day of the week that word begins or is, from three
  # letters on ("Jan", "Sept", "january"); nil for another word
  def self.__name_index(names, word)
    return nil if word.size < 3
    w = word.capitalize
    size = names.size
    i = 0
    while i < size
      return i if names[i]&.start_with?(w)
      i += 1
    end
    nil
  end

  # a year of one or two digits is one from 1969 to 2068, unless comp is
  # false. An era mark (bc) flips the year first, as CRuby's parse_bc: 1 BC
  # is the year 0, and 50 BC is -49, which no longer completes
  def self.__year(s, comp = true, bc = false)
    y = s.to_i
    y = 1 - y if bc
    return y if !comp || y < 0 || 2 < s.size || s.start_with?("-") || s.start_with?("+")
    y >= 69 ? y + 1900 : y + 2000
  end

  def self.__set_time(h, hour, min, sec, frac, zone)
    h[:hour] = hour.to_i if hour
    h[:min] = min.to_i if min
    h[:sec] = sec.to_i if sec
    h[:sec_fraction] = Rational(frac.to_i, 10**frac.size) if frac
    if zone
      h[:zone] = zone
      h[:offset] = __zone_to_offset(zone)
    end
    h
  end

  # The String to parse: a TypeError for another object, an ArgumentError
  # for one longer than limit
  def self.__check_str(str, limit = nil)
    unless str.is_a?(String)
      raise TypeError, "no implicit conversion of #{str.nil? ? "nil" : str.class} into String"
    end
    if limit && limit < str.size
      raise ArgumentError, "string length (#{str.size}) exceeds the limit #{limit}"
    end
    str
  end

  # ---- _parse ----

  ZONE_PATTERN = "(?:GMT|UTC?)?[-+]\\d+(?:[,.:]\\d+(?::\\d+)?)?|[A-Z]+(?:\\sDST)?\\b"
  PARSE_COMPACT = /\A(\d{4})(\d{2})(\d{2})(?:T?(\d{2})(\d{2})(?:(\d{2})(?:[.,](\d+))?)?\s*(Z|[-+]\d{2}(?::?\d{2})?)?)?\z/i
  PARSE_TIME = Regexp.new("(\\d{1,2})(?::(\\d{1,2})(?::(\\d{1,2})(?:[.,](\\d+))?)?(?:\\s*([AP])(?:M\\b|\\.M\\.))?|\\s*([AP])(?:M\\b|\\.M\\.))(?:\\s*(#{ZONE_PATTERN}))?", Regexp::IGNORECASE)
  # 10h 20m 30s; the fraction is ignored, as in CRuby. Minutes without the m
  # are next to the h, as those after a space may be the day of a date
  PARSE_HOURS = Regexp.new("(\\d{1,2})\\s*H(?:(?:\\s+(?=\\d+M))?(\\d{1,2})(?:M(?:\\s*(\\d{1,2})(?:[.,]\\d+)?S)?)?)?\\b(?:\\s*([AP])(?:M\\b|\\.M\\.))?(?:\\s*(#{ZONE_PATTERN}))?", Regexp::IGNORECASE)
  # the offset of a zone after its name
  PARSE_ZONE_OFFSET = /\A\s+([-+]\d{2}:?\d{2})(?=\s|\z)/
  # a comment after the zone; not a day of the week, which CRuby reads
  PARSE_COMMENT = /\A\s*\((?!(?:sun|mon|tue|wed|thu|fri|sat)[a-z]*\))[^()]*\)/i
  PARSE_WDAY = /\A([A-Z]{3,})\.?,?(?:\s+|\z)/i
  PARSE_YMD = /\A([-+]?\d{4,})-(\d{1,2})-(\d{1,2})\z|\A(\d{4})(?:\/(\d{1,2})\/|\.\s*(\d{1,2})\.\s*)(\d{1,2})\z|\A(\d{4})(\d{2})(\d{2})\z/
  PARSE_DMY4 = /\A(\d{1,2})(?:([-\/])(\d{1,2})\2|\.\s*(\d{1,2})\.\s*)(\d{4})\z/
  PARSE_DMY = /\A(\d{1,2})(?:st|nd|rd|th)?(?:\s+|[-\/])([A-Z]{3,})\.?(?:(?:,\s*|[-\/]|\s+)(-?\d+))?\z/i
  PARSE_MDY = /\A([A-Z]{3,})\.?\s+(\d{1,2})(?:st|nd|rd|th)?(?:(?:,\s*|\s+)(-?\d+))?\z/i
  PARSE_MDY4 = /\A([A-Z]{3,})([-\/])(\d{1,2})\2(\d{4})\z/i
  PARSE_YMD_NAME = /\A(\d{4})(?:\s+|[-\/])([A-Z]{3,})\.?(?:\s+|[-\/])(\d{1,2})(?:st|nd|rd|th)?\z/i
  PARSE_MY = /\A([A-Z]{3,})\.?(?:(?:\s+|-)(\d{4}))?\z/i
  PARSE_WEEK = /\A(\d{4})-W(\d{2})(?:-(\d))?\z/i
  PARSE_YDAY = /\A(\d{4})-(\d{3})\z/
  PARSE_SLA2 = /\A(\d+)\/(\d+)\z/
  PARSE_BC = /\b(?:bce?\b\.?|b\.c\.(?:e\.)?)/i

  # The parts of str as a Hash (:year, :mon, :mday, :hour, :min, :sec,
  # :sec_fraction, :offset, :zone, :wday, and :yday, :cwyear, :cweek and
  # :cwday). A string is a day of the week, a date and a time with a zone,
  # each of them optional; the time may stand within the date, as asctime
  # writes it. {} for anything else: no part is guessed, and a string that
  # leaves something over has no parts.
  def self._parse(str, comp = true, limit: 128)
    s = __check_str(str, limit).strip
    h = {} #: Hash[Symbol, untyped]
    if (m = PARSE_COMPACT.match(s))
      h[:year] = m[1].to_i
      h[:mon] = m[2].to_i
      h[:mday] = m[3].to_i
      return __set_time(h, m[4], m[5], m[6], m[7], m[8])
    end
    m = PARSE_TIME.match(s)
    # after a sign it is the offset of a zone
    if (!m || /[-+]\z/.match(m.pre_match)) && (hours = PARSE_HOURS.match(s))
      m = hours
      ampm = m[4]
      zone = m[5]
    elsif m
      frac = m[4]
      ampm = m[5] || m[6]
      zone = m[7]
    end
    if m
      post = m.post_match
      if zone
        # skipped when it is that of the name, and a contradiction otherwise
        if (off = __zone_to_offset(zone)) && (z = PARSE_ZONE_OFFSET.match(post)) && off == __zone_to_offset(z[1].to_s)
          post = z.post_match
        end
        if (comment = PARSE_COMMENT.match(post))
          post = comment.post_match
        end
      end
      s = __around_time(m.pre_match, post) or return {}
      __set_time(h, m[1], m[2], m[3], frac, zone)
      h[:hour] = h[:hour] % 12 + (ampm.downcase == "p" ? 12 : 0) if ampm
    end
    # An era mark, as CRuby's parse_bc: 1 BC is the year 0 (see __year)
    bc = false
    if (m = PARSE_BC.match(s))
      bc = true
      s = "#{m.pre_match} #{m.post_match}".strip
    end
    if (m = PARSE_WDAY.match(s)) && (wday = __name_index(DAYNAMES, m[1].to_s))
      h[:wday] = wday
      s = m.post_match
    end
    h = __parse_date(h, s, comp, bc) || {} unless s.empty?
    h
  end

  # What stands before and after a time, as the date to read; nil when the
  # time is a part of something else
  def self.__around_time(pre, post)
    return nil unless post.empty? || /\A[\s,]/.match(post)
    if pre.empty?
      return post.strip
    elsif /\dT\z/i.match(pre)
      pre = pre[0, pre.size - 1].to_s
    elsif !/[\s,]\z/.match(pre)
      return nil
    end
    pre = pre.strip
    pre = pre[0, pre.size - 1].to_s if pre.end_with?(",")
    post = post.strip
    post.empty? ? pre : "#{pre} #{post}"
  end

  def self.__parse_date(h, s, comp, bc = false)
    if (m = PARSE_YMD.match(s))
      h[:year] = __year((m[1] || m[4] || m[8]).to_s, false, bc)
      h[:mon] = (m[2] || m[5] || m[6] || m[9]).to_i
      h[:mday] = (m[3] || m[7] || m[10]).to_i
      return h
    elsif (m = PARSE_DMY4.match(s))
      h[:year] = __year(m[5].to_s, false, bc)
      h[:mon] = (m[3] || m[4]).to_i
      h[:mday] = m[1].to_i
      return h
    elsif (m = PARSE_DMY.match(s))
      mon = m[2]
      h[:mday] = m[1].to_i
      year = m[3]
    elsif (m = PARSE_MDY.match(s))
      mon = m[1]
      h[:mday] = m[2].to_i
      year = m[3]
    elsif (m = PARSE_MDY4.match(s))
      mon = m[1]
      h[:mday] = m[3].to_i
      year = m[4]
    elsif (m = PARSE_YMD_NAME.match(s))
      year = m[1]
      mon = m[2]
      h[:mday] = m[3].to_i
    elsif (m = PARSE_MY.match(s))
      mon = m[1]
      year = m[2]
    elsif (m = PARSE_SLA2.match(s))
      # two numbers with a slash: a year and a month when one has more than
      # two digits, a month and a day otherwise (CRuby's parse_sla); when
      # both have, its s3e lands on the second as the year, the first as
      # the day
      a = m[1].to_s
      b = m[2].to_s
      if 2 < a.size && 2 < b.size
        h[:year] = __year(b, false, bc)
        h[:mday] = a.to_i
      elsif 2 < a.size
        h[:year] = __year(a, false, bc)
        h[:mon] = b.to_i
      elsif 2 < b.size
        h[:year] = __year(b, false, bc)
        h[:mon] = a.to_i
      else
        h[:mon] = a.to_i
        h[:mday] = b.to_i
      end
      return h
    elsif h.empty? && (m = PARSE_WEEK.match(s))
      h[:cwyear] = __year(m[1].to_s, false, bc)
      h[:cweek] = m[2].to_i
      h[:cwday] = m[3].to_i if m[3]
      return h
    elsif h.empty? && (m = PARSE_YDAY.match(s))
      h[:year] = __year(m[1].to_s, false, bc)
      h[:yday] = m[2].to_i
      return h
    else
      return nil
    end
    h[:mon] = __name_index(MONTHNAMES, mon.to_s) or return nil
    h[:year] = __year(year, comp, bc) if year
    h
  end

  # ---- one format each ----
  # These take their own format only, so they can check an input.

  ISO_EXTENDED = /\A\s*(?:([-+]?(?:\d{4,}|\d{2}))-(\d{2})(?:-(\d{2}))?|([-+]?(?:\d{4,}|\d{2}))-(\d{3})|(\d{4}|\d{2})-W(\d{2})-(\d))(?:T(\d{2}):(\d{2})(?::(\d{2})(?:[.,](\d+))?)?(Z|[-+]\d{2}(?::?\d{2})?)?)?\s*\z/i
  ISO_BASIC = /\A\s*(?:([-+]?(?:\d{4}|\d{2}))(\d{2})(\d{2})|([-+]?(?:\d{4}|\d{2}))(\d{3})|(\d{4}|\d{2})W(\d{2})(\d))(?:T(\d{2})(\d{2})(?:(\d{2})(?:[.,](\d+))?)?(Z|[-+]\d{2}(?::?\d{2})?)?)?\s*\z/i
  ISO_TIME = /\A\s*(\d{2}):(\d{2})(?::(\d{2})(?:[.,](\d+))?(Z|[-+]\d{2}(?::?\d{2})?)?)?\s*\z/i
  ISO_BASIC_TIME = /\A\s*(\d{2})(\d{2})(?:(\d{2})(?:[.,](\d+))?(Z|[-+]\d{2}(?::?\d{2})?)?)?\s*\z/i
  RFC3339 = /\A\s*(-?\d{4})-(\d{2})-(\d{2})[T\s](\d{2}):(\d{2}):(\d{2})(?:\.(\d+))?(Z|[-+]\d{2}:\d{2})\s*\z/i
  XMLSCHEMA = /\A\s*(-?\d{4,})(?:-(\d{2})(?:-(\d{2}))?)?(?:T(\d{2}):(\d{2}):(\d{2})(?:\.(\d+))?)?(Z|[-+]\d{2}:\d{2})?\s*\z/i
  XMLSCHEMA_TIME = /\A\s*(\d{2}):(\d{2}):(\d{2})(?:\.(\d+))?(Z|[-+]\d{2}:\d{2})?\s*\z/i
  WDAY = "(Sun|Mon|Tue|Wed|Thu|Fri|Sat)"
  MON = "(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)"
  HMS = "(\\d{2}):(\\d{2}):(\\d{2})"
  RFC2822 = Regexp.new("\\A\\s*(?:#{WDAY}\\s*,\\s+)?(\\d{1,2})\\s+#{MON}\\s+(-?\\d{4,}|\\d{2,3})\\s+(\\d{2}):(\\d{2})(?::(\\d{2}))?\\s*([-+]\\d{4}|UT|GMT|[ECMP][SD]T|[A-IK-Z])\\s*\\z", Regexp::IGNORECASE)
  HTTPDATE = Regexp.new("\\A\\s*#{WDAY}\\s*,\\s+(\\d{2})\\s+#{MON}\\s+(-?\\d{4})\\s+#{HMS}\\s+(GMT)\\s*\\z", Regexp::IGNORECASE)
  # RFC 850, with the whole name of the day
  HTTPDATE_850 = Regexp.new("\\A\\s*(Sunday|Monday|Tuesday|Wednesday|Thursday|Friday|Saturday)\\s*,\\s+(\\d{2})\\s*-\\s*#{MON}\\s*-\\s*(\\d{2})\\s+#{HMS}\\s+(GMT)\\s*\\z", Regexp::IGNORECASE)
  HTTPDATE_ASCTIME = Regexp.new("\\A\\s*#{WDAY}\\s+#{MON}\\s+(\\d{1,2})\\s+#{HMS}\\s+(\\d{4})\\s*\\z", Regexp::IGNORECASE)

  def self._iso8601(str, limit: 128)
    h = {} #: Hash[Symbol, untyped]
    return h if str.nil?
    s = __check_str(str, limit)
    if (m = ISO_EXTENDED.match(s) || ISO_BASIC.match(s))
      if m[1]
        h[:year] = __year(m[1].to_s)
        h[:mon] = m[2].to_i
        h[:mday] = m[3].to_i if m[3]
      elsif m[4]
        h[:year] = __year(m[4].to_s)
        h[:yday] = m[5].to_i
      else
        h[:cwyear] = __year(m[6].to_s)
        h[:cweek] = m[7].to_i
        h[:cwday] = m[8].to_i
      end
      __set_time(h, m[9], m[10], m[11], m[12], m[13])
    elsif (m = ISO_TIME.match(s) || ISO_BASIC_TIME.match(s))
      __set_time(h, m[1], m[2], m[3], m[4], m[5])
    end
    h
  end

  def self._rfc3339(str, limit: 128)
    __ymd_match(RFC3339, str, limit) || {}
  end

  def self._xmlschema(str, limit: 128)
    h = __ymd_match(XMLSCHEMA, str, limit)
    return h if h
    h = {} #: Hash[Symbol, untyped]
    if str && (m = XMLSCHEMA_TIME.match(str))
      __set_time(h, m[1], m[2], m[3], m[4], m[5])
    end
    h
  end

  def self.__ymd_match(re, str, limit)
    return nil if str.nil?
    m = re.match(__check_str(str, limit)) or return nil
    h = { year: m[1].to_i } #: Hash[Symbol, untyped]
    h[:mon] = m[2].to_i if m[2]
    h[:mday] = m[3].to_i if m[3]
    __set_time(h, m[4], m[5], m[6], m[7], m[8])
  end

  def self._rfc2822(str, limit: 128)
    return {} if str.nil?
    m = RFC2822.match(__check_str(str, limit)) or return {}
    year = m[4].to_s
    y = year.to_i
    # RFC 2822, 4.3: two digits from 50 on and three digits count from 1900
    y += y < 50 ? 2000 : 1900 if year.size < 4
    __dmy_hash(m, y)
  end

  def self._httpdate(str, limit: 128)
    return {} if str.nil?
    s = __check_str(str, limit)
    if (m = HTTPDATE.match(s))
      __dmy_hash(m, m[4].to_i)
    elsif (m = HTTPDATE_850.match(s))
      __dmy_hash(m, __year(m[4].to_s))
    elsif (m = HTTPDATE_ASCTIME.match(s))
      h = { wday: __name_index(DAYNAMES, m[1].to_s), mon: __name_index(MONTHNAMES, m[2].to_s),
            mday: m[3].to_i, year: m[7].to_i } #: Hash[Symbol, untyped]
      __set_time(h, m[4], m[5], m[6], nil, nil)
    else
      {}
    end
  end

  # the Hash of a match of a day of the week, day, month, year, hour,
  # minute, second and zone
  def self.__dmy_hash(m, year)
    h = { mday: m[2].to_i, mon: __name_index(MONTHNAMES, m[3].to_s), year: year } #: Hash[Symbol, untyped]
    h[:wday] = __name_index(DAYNAMES, m[1].to_s) if m[1]
    __set_time(h, m[5], m[6], m[7], nil, m[8])
  end

  class << self
    alias _rfc822 _rfc2822
  end

  # ---- a Date from a Hash ----

  # The keys that name a day, by the kind of date they make. The kind with
  # the most keys in a Hash is what the Hash means, the first one of equals.
  # A nil kind is not completed.
  FRAG_KINDS = [
    [:ordinal, [:year, :yday]],
    [:civil, [:year, :mon, :mday]],
    [:commercial, [:cwyear, :cweek, :cwday]],
    [:wday, [:wday]],
    [:wnum0, [:year, :wnum0, :wday]],
    [:wnum1, [:year, :wnum1, :wday]],
    [nil, [:cwyear, :cweek, :wday]],
    [nil, [:year, :wnum0, :cwday]],
    [nil, [:year, :wnum1, :cwday]]
  ]

  def self.__frag_kind(h)
    best = nil
    best_count = 0
    size = FRAG_KINDS.size
    i = 0
    while i < size
      keys = FRAG_KINDS[i][1]
      count = 0
      j = keys.size
      while 0 < j
        j -= 1
        count += 1 if h[keys[j]]
      end
      if best_count < count
        best = FRAG_KINDS[i][0]
        best_count = count
      end
      i += 1
    end
    best
  end

  # The Julian day h names, nil when it names none or an invalid one
  def self.__hash_jd(h)
    h = __complete(h)
    return h[:jd] if h[:jd]
    year = h[:year]
    cwday = h[:cwday]
    wday = h[:wday]
    jd = nil #: Integer?
    jd = __ordinal_jd(year, h[:yday]) if year && h[:yday]
    jd ||= __civil_jd(year, h[:mon], h[:mday]) if year && h[:mon] && h[:mday]
    if (d = cwday || (wday == 0 ? 7 : wday)) && h[:cwyear] && h[:cweek]
      jd ||= __commercial_jd(h[:cwyear], h[:cweek], d)
    end
    if (d = wday || cwday) && year
      jd ||= __weeknum_jd(year, h[:wnum0], d % 7, 0) if h[:wnum0]
      jd ||= __weeknum_jd(year, h[:wnum1], d % 7, 1) if h[:wnum1]
    end
    jd
  end

  # h with the parts it lacks for its kind of date: today's before the first
  # part given, the first ones after it
  def self.__complete(h)
    year = h[:year]
    return h if h[:yday].nil? && year && h[:mon] && h[:mday]
    kind = __frag_kind(h) or return h
    today = Date.today
    h = h.dup
    case kind
    when :ordinal
      h[:year] ||= today.year
      h[:yday] ||= 1
    when :civil
      unless year
        h[:year] = today.year
        h[:mon] ||= today.mon
      end
      h[:mon] ||= 1
      h[:mday] ||= 1
    when :commercial
      unless h[:cwyear]
        h[:cwyear] = today.cwyear
        h[:cweek] ||= today.cweek
      end
      h[:cweek] ||= 1
      h[:cwday] ||= 1
    when :wday
      h[:jd] = today.jd - today.wday + h[:wday]
    else
      h[:year] ||= today.year
      h[kind] ||= 0
      h[:wday] ||= kind == :wnum1 ? 1 : 0
    end
    h
  end

  # The day wday of week w, as %U (monday: 0) and %W (1) count the weeks
  def self.__weeknum_jd(y, w, wday, monday)
    jan1 = __civil_to_jd(y, 1, 1)
    # the first day of week 1 is the first Sunday or Monday
    first = jan1 + (monday - (jan1 + 1)) % 7
    jd = first + (w - 1) * 7 + (wday - monday) % 7
    jan1 <= jd && jd < jan1 + __days_in_year(y) ? jd : nil
  end

  def self.__from_hash(h)
    if (secs = h[:seconds])
      # the day at the zone of the Hash
      secs = __radd(secs, h[:offset] || 0)
      return __new_jd(UNIX_EPOCH_JD + secs.floor.div(86400))
    end
    __new_jd(__hash_jd(h))
  end

  def self.parse(str = "-4712-01-01", comp = true, _start = ITALY, limit: 128)
    __from_hash(_parse(str, comp, limit: limit))
  end

  def self.iso8601(str = "-4712-01-01", _start = ITALY, limit: 128)
    __from_hash(_iso8601(str, limit: limit))
  end

  def self.rfc3339(str = "-4712-01-01T00:00:00+00:00", _start = ITALY, limit: 128)
    __from_hash(_rfc3339(str, limit: limit))
  end

  def self.xmlschema(str = "-4712-01-01", _start = ITALY, limit: 128)
    __from_hash(_xmlschema(str, limit: limit))
  end

  def self.rfc2822(str = "Mon, 1 Jan -4712 00:00:00 +0000", _start = ITALY, limit: 128)
    __from_hash(_rfc2822(str, limit: limit))
  end
  class << self
    alias rfc822 rfc2822
  end

  def self.httpdate(str = "Mon, 01 Jan -4712 00:00:00 GMT", _start = ITALY, limit: 128)
    __from_hash(_httpdate(str, limit: limit))
  end

  # ---- strptime ----

  # conversion => [key, digits, least, greatest, a space may stand for the
  # first digit]
  STRPTIME_NUMBERS = {
    "d" => [:mday, 2, 1, 31, true], "e" => [:mday, 2, 1, 31, true],
    "H" => [:hour, 2, 0, 24, true], "k" => [:hour, 2, 0, 24, true],
    "I" => [:hour, 2, 1, 12, true], "l" => [:hour, 2, 1, 12, true],
    "j" => [:yday, 3, 1, 366, false], "M" => [:min, 2, 0, 59, false],
    "m" => [:mon, 2, 1, 12, false], "S" => [:sec, 2, 0, 60, false],
    "U" => [:wnum0, 2, 0, 53, false], "W" => [:wnum1, 2, 0, 53, false],
    "u" => [:cwday, 1, 1, 7, false], "V" => [:cweek, 2, 1, 53, false],
    "w" => [:wday, 1, 0, 6, false]
  }

  # the conversions that stand for others
  STRPTIME_FORMATS = {
    "c" => "%a %b %e %H:%M:%S %Y", "D" => "%m/%d/%y", "x" => "%m/%d/%y",
    "F" => "%Y-%m-%d", "R" => "%H:%M", "r" => "%I:%M:%S %p",
    "T" => "%H:%M:%S", "X" => "%H:%M:%S", "v" => "%e-%b-%Y",
    "n" => " ", "t" => " ", "+" => "%a %b %e %H:%M:%S %Z %Y"
  }

  STRPTIME_ZONE = Regexp.new("\\A(?:#{ZONE_PATTERN})", Regexp::IGNORECASE)

  # What str holds by the conversions of fmt, as a Hash: nil when it does
  # not match, or when a value is out of its range. :leftover is the rest
  # of str.
  def self._strptime(str, fmt = "%F")
    __check_str(str)
    __check_str(fmt)
    h = {} #: Hash[Symbol, untyped]
    si = __strptime(h, str, 0, fmt) or return nil
    h[:leftover] = str[si..-1] if si < str.size
    merid = h.delete(:_merid)
    h[:hour] = h[:hour] % 12 + merid if merid && h[:hour]
    cent = h.delete(:_cent)
    if cent
      h[:year] += cent * 100 if h[:year]
      h[:cwyear] += cent * 100 if h[:cwyear]
    end
    h
  end

  # Reads str from si on into h; the index after what was read, or nil
  def self.__strptime(h, str, si, fmt)
    fi = 0
    fsize = fmt.size
    while fi < fsize
      c = fmt[fi].to_s
      fi += 1
      if c == " " || ("\t" <= c && c <= "\r")
        si += 1 while /\A\s/.match(str[si].to_s)
        next
      end
      if c != "%" || fi == fsize
        return nil unless str[si] == c
        si += 1
        next
      end
      conv = fmt[fi].to_s
      fi += 1
      # %Ex and %Od are %x and %d, and %:z is %z, when CRuby has the pair
      if (conv == "E" && "cCxXyY".include?(fmt[fi] || "-")) ||
         (conv == "O" && "deHImMSuUVwWy".include?(fmt[fi] || "-"))
        conv = fmt[fi].to_s
        fi += 1
      elsif conv == ":" && (m = /\A:{0,2}z/.match(fmt[fi, 3].to_s))
        conv = "z"
        fi += m[0].to_s.size
      end
      si = __strptime_conv(h, str, si, conv, __strptime_number?(fmt, fi)) or return nil
    end
    si
  end

  # whether a number comes next in fmt, so that the one before it has to
  # keep to its digits
  def self.__strptime_number?(fmt, fi)
    c = fmt[fi].to_s
    if c == "%"
      fi += 1
      c = fmt[fi].to_s
      c = fmt[fi + 1].to_s if c == "E" || c == "O"
      return true if c != "" && "CDdeFGgHIjkLlMmNQRrSsTUuVvWwXxYy".include?(c)
    end
    "0" <= c && c <= "9"
  end

  # the digits at si, max at most
  def self.__digits(str, si, max)
    i = si
    size = str.size
    size = si + max if si + max < size
    i += 1 while i < size && "0" <= str[i].to_s && str[i].to_s <= "9"
    str[si, i - si].to_s
  end

  def self.__strptime_conv(h, str, si, conv, number_next)
    if (spec = STRPTIME_NUMBERS[conv])
      max = spec[1]
      if spec[4] && str[si] == " "
        si += 1
        max -= 1
      end
      s = __digits(str, si, max)
      return nil if s.empty?
      n = s.to_i
      return nil if n < spec[2] || spec[3] < n
      h[spec[0]] = n
      return si + s.size
    end
    if (sub = STRPTIME_FORMATS[conv])
      return __strptime(h, str, si, sub)
    end
    case conv
    when "Y", "G", "C", "y", "g", "L", "N", "s", "Q"
      __strptime_signed(h, str, si, conv, number_next)
    when "A", "a"
      __strptime_name(h, :wday, DAYNAMES, str, si)
    when "B", "b", "h"
      __strptime_name(h, :mon, MONTHNAMES, str, si)
    when "P", "p"
      m = /\A([ap])(?:m|\.m\.)/i.match(str[si..-1].to_s) or return nil
      h[:_merid] = m[1].to_s.downcase == "p" ? 12 : 0
      si + m[0].to_s.size
    when "Z", "z"
      m = STRPTIME_ZONE.match(str[si..-1].to_s) or return nil
      zone = m[0].to_s
      h[:zone] = zone
      h[:offset] = __zone_to_offset(zone)
      si + zone.size
    when "%"
      str[si] == "%" ? si + 1 : nil
    else
      # no conversion: the two characters as they are
      str[si, conv.size + 1] == "%" + conv ? si + conv.size + 1 : nil
    end
  end

  def self.__strptime_signed(h, str, si, conv, number_next)
    sign = 1
    if "YLNsQ".include?(conv) && (str[si] == "-" || str[si] == "+")
      sign = -1 if str[si] == "-"
      si += 1
    end
    max = case conv
          when "y", "g" then 2
          when "s", "Q" then str.size
          when "C" then number_next ? 2 : str.size
          when "L" then number_next ? 3 : str.size
          when "N" then number_next ? 9 : str.size
          else number_next ? 4 : str.size
          end
    s = __digits(str, si, max)
    return nil if s.empty?
    n = s.to_i * sign
    case conv
    when "Y", "G"
      h[conv == "Y" ? :year : :cwyear] = n
    when "y", "g"
      h[conv == "y" ? :year : :cwyear] = n
      h[:_cent] ||= n >= 69 ? 19 : 20
    when "C" then h[:_cent] = n
    when "s" then h[:seconds] = n
    when "Q" then h[:seconds] = Rational(n, 1000)
    else h[:sec_fraction] = Rational(n, 10**s.size)
    end
    si + s.size
  end

  # a name of names in full, else its first three letters
  def self.__strptime_name(h, key, names, str, si)
    i = __name_index(names, str[si, 3].to_s) or return nil
    h[key] = i
    name = names[i].to_s
    si + (str[si, name.size].to_s.downcase == name.downcase ? name.size : 3)
  end

  def self.strptime(str = "-4712-01-01", fmt = "%F", _start = ITALY)
    # what is left of str after fmt is ignored, as in CRuby
    __from_hash(_strptime(str, fmt) || {})
  end
end
