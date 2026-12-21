# DateTime, as CRuby's: a Date with a time of day and an offset from UTC
class DateTime < Date
  # jd: the day; df: seconds into the day, in UTC; sf: Rational fraction
  # of a second; of: the offset from UTC in seconds
  def self.__new_parts(jd, df, sf, of)
    obj = allocate
    obj.__send__(:__init_parts, jd, df, sf, of)
    obj
  end

  def __init_parts(jd, df, sf, of)
    while df < 0
      df += 86400
      jd -= 1
    end
    while df >= 86400
      df -= 86400
      jd += 1
    end
    @jd = jd
    @df = df
    @sf = sf
    @of = of
  end
  private :__init_parts

  # The offset argument in seconds: a String, or a part of a day. One
  # that is neither, or past a day, counts as 0, as in CRuby.
  def self.__offset_seconds(of)
    case of
    when String then __offset_or_zero(Date.__zone_to_offset(of))
    when Numeric
      of = Date.__float_r(of, 86400) if of.is_a?(Float)
      __offset_or_zero((of * 86400).round) # steep:ignore NoMethod
    else raise TypeError, "expected numeric"
    end
  end

  def self.__offset_or_zero(secs)
    secs && -86400 <= secs && secs <= 86400 ? secs : 0
  end

  # Seconds into the day for an hour, minute and second, the negative ones
  # counted from the end; an Error when out of range. 24:00:00 is the only
  # time of hour 24.
  def self.__time_seconds(h, min, s)
    h += 24 if h < 0
    min += 60 if min < 0
    s += 60 if s < 0
    if h < 0 || 24 < h || min < 0 || 59 < min || s < 0 || 59 < s || (h == 24 && (0 < min || 0 < s))
      raise Error, "invalid date"
    end
    h * 3600 + min * 60 + s
  end

  # [seconds into the day, the fraction of a day], of the time arguments
  # (hour, minute, second), after a day with the fraction fr. Only the last
  # argument may have a fraction.
  def self.__time_args(fr, time)
    size = time.size
    raise Error, "invalid fraction" if fr && 0 < size
    h = min = s = 0
    if 0 < size
      h, fr = Date.__split(time[0], "hour", 24)
      raise Error, "invalid fraction" if fr && 1 < size
    end
    if 1 < size
      min, fr = Date.__split(time[1], "minute", 1440)
      raise Error, "invalid fraction" if fr && 2 < size
    end
    s, fr = Date.__split(time[2], "second", 86400) if 2 < size
    [__time_seconds(h, min, s), fr]
  end

  # The constructors. rest: hour, minute, second, offset and start.

  def initialize(*args)
    __init_civil(*args)
  end

  def __init_civil(y = -4712, m = 1, d = 1, *rest)
    y = Date.__int(y, "year")
    m = Date.__int(m, "month")
    d, fr = Date.__split(d, "day")
    __init_args(Date.__civil_jd(y, m, d), fr, rest)
  end
  private :__init_civil

  # jd is nil for an invalid day; fr the fraction of it
  def __init_args(jd, fr, rest)
    if 5 < rest.size
      raise ArgumentError, "wrong number of arguments"
    end
    secs, fr = DateTime.__time_args(fr, rest[0, 3] || [])
    raise Error, "invalid date" unless jd
    of = 3 < rest.size ? DateTime.__offset_seconds(rest[3]) : 0
    sf = Rational(0)
    if fr
      f = Rational(fr.numerator * 86400, fr.denominator)
      whole = f.floor
      secs += whole
      sf = Date.__radd(f, -whole)
    end
    __init_parts(jd, secs - of, sf, of)
  end
  private :__init_args

  def self.__new_args(jd, fr, rest)
    obj = allocate
    obj.__send__(:__init_args, jd, fr, rest)
    obj
  end

  def self.jd(jd = 0, *rest)
    jd, fr = Date.__split(jd, "jd")
    __new_args(jd, fr, rest)
  end

  def self.ordinal(y = -4712, yd = 1, *rest)
    y = Date.__int(y, "year")
    yd, fr = Date.__split(yd, "yday")
    __new_args(Date.__ordinal_jd(y, yd), fr, rest)
  end

  def self.commercial(y = -4712, w = 1, d = 1, *rest)
    y = Date.__int(y, "year")
    w = Date.__int(w, "cweek")
    d, fr = Date.__split(d, "cwday")
    __new_args(Date.__commercial_jd(y, w, d), fr, rest)
  end

  def self.now(_start = ITALY)
    __from_time(Time.now)
  end

  class << self
    undef_method :today
  end

  # the DateTime of a Time, at its offset
  def self.__from_time(t)
    jd = Date.__civil_to_jd(t.year, t.mon, t.mday)
    of = t.utc_offset
    __new_parts(jd, t.hour * 3600 + t.min * 60 + t.sec - of, Rational(t.usec, 1_000_000), of)
  end

  # parse, iso8601 and the others of Date make a DateTime through this
  def self.__from_hash(h)
    of = __offset_or_zero(h[:offset])
    if (secs = h[:seconds])
      whole = secs.floor
      return __new_parts(UNIX_EPOCH_JD + whole.div(86400), whole % 86400, Date.__radd(secs, -whole), of)
    end
    jd = Date.__hash_jd(h)
    # a time alone is today's
    jd = Date.today.jd if jd.nil? && (h[:hour] || h[:min] || h[:sec]) && Date.__frag_kind(h).nil?
    raise Error, "invalid date" unless jd
    sec = h[:sec] || 0
    # a leap second is the one before
    secs = __time_seconds(h[:hour] || 0, h[:min] || 0, sec == 60 ? 59 : sec)
    __new_parts(jd, secs - of, h[:sec_fraction] || Rational(0), of)
  end

  def self.strptime(str = "-4712-01-01T00:00:00+00:00", fmt = "%FT%T%z", _start = ITALY)
    super(str, fmt)
  end

  def __local
    @local ||= begin
      t = @df + @of
      jd = @jd
      while t < 0
        t += 86400
        jd -= 1
      end
      while t >= 86400
        t -= 86400
        jd += 1
      end
      [jd, t]
    end
  end
  private :__local

  # the civil date in the local offset
  def __civil
    @civil ||= Date.__jd_to_civil(__local[0])
  end
  protected :__civil

  def jd
    __local[0]
  end

  def ajd
    sf = @sf
    sd = sf.denominator
    Rational(((2 * @jd - 1) * 43200 + @df) * sd + sf.numerator, 86400 * sd)
  end

  def day_fraction
    sf = @sf
    sd = sf.denominator
    Rational(__local[1] * sd + sf.numerator, 86400 * sd)
  end

  def hour
    __local[1] / 3600
  end

  def min
    (__local[1] % 3600) / 60
  end
  alias minute min

  def sec
    __local[1] % 60
  end
  alias second sec

  def sec_fraction
    @sf
  end
  alias second_fraction sec_fraction

  def usec
    sf = @sf
    (sf.numerator * 1_000_000).div(sf.denominator)
  end

  def nsec
    sf = @sf
    (sf.numerator * 1_000_000_000).div(sf.denominator)
  end

  def offset
    Rational(@of, 86400)
  end

  def utc_offset
    @of
  end

  def zone
    sign = @of < 0 ? "-" : "+"
    a = @of.abs
    "%s%02d:%02d" % [sign, a / 3600, (a % 3600) / 60]
  end

  def new_offset(of = 0)
    self.class.__new_parts(@jd, @df, @sf, DateTime.__offset_seconds(of))
  end

  def to_i
    (@jd - UNIX_EPOCH_JD) * 86400 + @df
  end
  # Time::Strftime reads these; CRuby's DateTime has none of them
  private :usec, :nsec, :utc_offset, :to_i

  def +(other)
    case other
    when Integer then self.class.__new_parts(@jd + other, @df, @sf, @of)
    when Rational, Float
      days = other.is_a?(Float) ? Date.__float_r(other, 86_400_000_000_000) : other.to_r
      # seconds into the day, over Integers (see Date.__radd)
      total = Date.__radd(Date.__radd(@df, @sf), Rational(days.numerator * 86400, days.denominator))
      days = total.floor.div(86400)
      rem = Date.__radd(total, -days * 86400)
      secs = rem.floor
      self.class.__new_parts(@jd + days, secs, Date.__radd(rem, -secs), @of)
    else raise TypeError, "expected numeric"
    end
  end

  def __plus_fraction(frac)
    self + frac
  end
  protected :__plus_fraction

  def >>(n)
    y, m, d = __shift_months(n)
    self.class.__new_parts(Date.__civil_to_jd(y, m, d), __local[1] - @of, @sf, @of)
  end

  def to_date
    Date.__new_jd(jd)
  end

  def to_datetime
    self
  end

  def to_time
    Time.at(to_i, usec, :usec).getlocal(@of)
  end

  def strftime(fmt = "%FT%T%:z")
    super(fmt)
  end

  def to_s
    strftime("%Y-%m-%dT%H:%M:%S%:z")
  end

  def iso8601(n = 0)
    n > 0 ? strftime("%Y-%m-%dT%H:%M:%S.%#{n}N%:z") : to_s
  end
  alias xmlschema iso8601
  alias rfc3339 iso8601

  def rfc2822
    strftime("%a, %-d %b %Y %H:%M:%S %z")
  end
  alias rfc822 rfc2822

  def httpdate
    new_offset(0).strftime("%a, %d %b %Y %H:%M:%S GMT")
  end

  def jisx0301(n = 0)
    time = n > 0 ? strftime("T%H:%M:%S.%#{n}N%:z") : strftime("T%H:%M:%S%:z")
    __jisx0301_date + time
  end

  def inspect
    "#<#{self.class}: #{self} ((#{@jd}j,#{@df}s,#{nsec}n),#{@of >= 0 ? "+" : "-"}#{@of.abs}s,#{ITALY}j)>"
  end

  def hash
    ajd.hash
  end

  def marshal_dump
    [0, @jd, @df, @sf, @of, ITALY]
  end

  def marshal_load(a)
    __init_parts(a[1], a[2], a[3], a[4])
  end

  def deconstruct_keys(keys)
    h = { year: year, month: month, day: day, yday: yday, wday: wday,
          hour: hour, min: min, sec: sec, sec_fraction: sec_fraction, zone: zone }
    return h if keys.nil?
    __pick(h, keys)
  end
end

class Date
  def to_datetime
    DateTime.__new_parts(@jd, 0, Rational(0), 0)
  end
end

class Time
  def to_datetime
    DateTime.__from_time(self)
  end
end
