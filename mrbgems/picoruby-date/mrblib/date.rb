# Date, as CRuby's date (date_core, a C extension there), in Ruby.
#
# Dates are proleptic Gregorian: the Julian calendar and the reform-day
# arguments (Date::ITALY and friends) are accepted and ignored. A Date keeps
# its chronological Julian Day Number in @jd.
class Date
  include Comparable
  # the formatter Time uses; Date answers the fields it reads
  include Time::Strftime

  class Error < ArgumentError; end

  MONTHNAMES = [nil, "January", "February", "March", "April", "May", "June",
                "July", "August", "September", "October", "November", "December"].freeze
  ABBR_MONTHNAMES = [nil, "Jan", "Feb", "Mar", "Apr", "May", "Jun",
                     "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"].freeze
  DAYNAMES = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"].freeze
  ABBR_DAYNAMES = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"].freeze

  ITALY = 2299161
  ENGLAND = 2361222
  JULIAN = Float::INFINITY
  GREGORIAN = -Float::INFINITY

  UNIX_EPOCH_JD = 2440588
  MJD_EPOCH_JD = 2400001
  LD_EPOCH_JD = 2299160

  # ---- calendar arithmetic (Howard Hinnant's algorithms, with Ruby's
  # floored division) ----

  def self.__civil_to_jd(y, m, d)
    y -= 1 if m <= 2
    # Ruby's / floors already; C's (y >= 0 ? y : y - 399) / 400 is its floor
    era = y / 400
    yoe = y - era * 400
    doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1
    doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
    era * 146097 + doe - 719468 + UNIX_EPOCH_JD
  end

  def self.__jd_to_civil(jd)
    z = jd - UNIX_EPOCH_JD + 719468
    era = z / 146097
    doe = z - era * 146097
    yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
    y = yoe + era * 400
    doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
    mp = (5 * doy + 2) / 153
    d = doy - (153 * mp + 2) / 5 + 1
    m = mp + (mp < 10 ? 3 : -9)
    [m <= 2 ? y + 1 : y, m, d]
  end

  # A Float as a Rational to the nanosecond of the unit it counts in (a day
  # is 86_400_000_000_000): mruby's Float#to_r is exact, with a
  # denominator near 2**55, and arithmetic on it overflows.
  def self.__float_r(f, unit)
    Rational((f * unit).round, unit)
  end

  # a + b for Rationals, over Integers, which grow into Bignums:
  # mruby's Rational raises when a cross product is past mrb_int.
  def self.__radd(a, b)
    a = a.to_r
    b = b.to_r
    ad = a.denominator
    bd = b.denominator
    Rational(a.numerator * bd + b.numerator * ad, ad * bd)
  end

  def self.gregorian_leap?(y)
    (y % 4 == 0 && y % 100 != 0) || y % 400 == 0
  end

  def self.leap?(y)
    gregorian_leap?(y)
  end

  def self.julian_leap?(y)
    y % 4 == 0
  end

  def self.__days_in_month(y, m)
    return 29 if m == 2 && gregorian_leap?(y)
    [0, 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][m]
  end

  def self.__days_in_year(y)
    gregorian_leap?(y) ? 366 : 365
  end

  # v as a whole number and the fraction left over, floored; a fraction in
  # the unit of `per_day` to a day comes back as one of a day
  def self.__split(v, name, per_day = 1)
    return [v, nil] if v.is_a?(Integer)
    raise TypeError, "invalid #{name} (not numeric)" unless v.is_a?(Numeric)
    whole = v.floor
    if v.is_a?(Float)
      r = __float_r(v - whole, 86_400_000_000_000 / per_day)
      # 1 when v is less than a nanosecond below the next whole number
      return [whole + 1, nil] if r == 1 && per_day == 1
    else
      r = __radd(v, -whole) # steep:ignore ArgumentTypeMismatch
    end
    [whole, r == 0 ? nil : Rational(r.numerator, r.denominator * per_day)]
  end

  # v as CRuby's NUM2INT takes it: truncated
  def self.__int(v, name)
    return v if v.is_a?(Integer)
    raise TypeError, "invalid #{name} (not numeric)" unless v.is_a?(Numeric)
    v.to_i # steep:ignore NoMethod
  end

  # The Julian days of whole numbers; nil when there is no such day. A
  # negative month, day or week counts from the end.

  def self.__civil_jd(y, m, d)
    m += 13 if m < 0
    return nil if m < 1 || m > 12
    dim = __days_in_month(y, m)
    d += dim + 1 if d < 0
    return nil if d < 1 || d > dim
    __civil_to_jd(y, m, d)
  end

  def self.__ordinal_jd(y, yd)
    diy = __days_in_year(y)
    yd += diy + 1 if yd < 0
    return nil if yd < 1 || yd > diy
    __civil_to_jd(y, 1, 1) + yd - 1
  end

  def self.__commercial_jd(y, w, d)
    d += 8 if d < 0
    return nil if d < 1 || d > 7
    weeks = __weeks_in_year(y)
    w += weeks + 1 if w < 0
    return nil if w < 1 || w > weeks
    # the Monday of week 1 is the Monday on or before January 4
    jan4 = __civil_to_jd(y, 1, 4)
    jan4 - jan4 % 7 + (w - 1) * 7 + (d - 1)
  end

  def self.valid_civil?(y, m, d, _start = ITALY)
    return false unless y.is_a?(Numeric) && m.is_a?(Numeric) && d.is_a?(Numeric)
    !__civil_jd(__int(y, "year"), __int(m, "month"), __int(d, "day")).nil?
  end

  def self.valid_date?(y, m, d, start = ITALY)
    valid_civil?(y, m, d, start)
  end

  def self.valid_ordinal?(y, yd, _start = ITALY)
    return false unless y.is_a?(Numeric) && yd.is_a?(Numeric)
    !__ordinal_jd(__int(y, "year"), __int(yd, "yday")).nil?
  end

  def self.valid_jd?(jd, _start = ITALY)
    jd.is_a?(Numeric)
  end

  def self.valid_commercial?(y, w, d, _start = ITALY)
    return false unless y.is_a?(Numeric) && w.is_a?(Numeric) && d.is_a?(Numeric)
    !__commercial_jd(__int(y, "year"), __int(w, "cweek"), __int(d, "cwday")).nil?
  end

  def self.__weeks_in_year(y)
    jan1 = __civil_to_jd(y, 1, 1)
    wday = (jan1 + 1) % 7
    (wday == 4 || (wday == 3 && gregorian_leap?(y))) ? 53 : 52
  end

  # ---- constructors ----
  # Only Date.new calls initialize, as in CRuby: a subclass's own initialize
  # is not run by the others, nor for a Date that a method answers.

  def self.__new_jd(jd, fr = nil)
    raise Error, "invalid date" unless jd
    obj = allocate
    obj.__send__(:__init_jd, jd, fr)
    obj
  end

  def self.jd(jd = 0, _start = ITALY)
    jd, fr = __split(jd, "jd")
    __new_jd(jd, fr)
  end

  def self.civil(*args)
    obj = allocate
    obj.__send__(:__init_civil, *args)
    obj
  end

  def self.ordinal(y = -4712, yd = 1, _start = ITALY)
    y = __int(y, "year")
    yd, fr = __split(yd, "yday")
    __new_jd(__ordinal_jd(y, yd), fr)
  end

  def self.commercial(y = -4712, w = 1, d = 1, _start = ITALY)
    y = __int(y, "year")
    w = __int(w, "cweek")
    d, fr = __split(d, "cwday")
    __new_jd(__commercial_jd(y, w, d), fr)
  end

  def self.today(_start = ITALY)
    t = Time.now
    civil(t.year, t.mon, t.mday)
  end

  # ---- instance ----

  def initialize(*args)
    __init_civil(*args) # steep:ignore UnexpectedPositionalArgument
  end

  # CRuby's Date.new drops the fraction of a day
  def __init_civil(y = -4712, m = 1, d = 1, _start = ITALY)
    y = Date.__int(y, "year")
    m = Date.__int(m, "month")
    jd = Date.__civil_jd(y, m, Date.__split(d, "day")[0])
    raise Error, "invalid date" unless jd
    __init_jd(jd)
  end
  private :__init_civil

  def __init_jd(jd, fr = nil)
    @jd = jd
    @fr = fr
  end
  private :__init_jd

  def jd
    @jd
  end

  def ajd
    fr = @fr
    a = Rational(2 * @jd - 1, 2)
    fr ? Date.__radd(a, fr) : a
  end

  def amjd
    Date.__radd(ajd, Rational(-4800001, 2))
  end

  # From here on jd, not @jd: a DateTime's day is the one at its offset

  def mjd
    jd - MJD_EPOCH_JD
  end

  def ld
    jd - LD_EPOCH_JD
  end

  # the fraction of a day added to the Date, as a Rational
  def day_fraction
    @fr || Rational(0)
  end

  # A frozen one cannot keep it, and works it out each time
  def __civil
    civil = @civil
    return civil if civil
    civil = Date.__jd_to_civil(@jd)
    @civil = civil unless frozen?
    civil
  end
  protected :__civil

  def year
    __civil[0]
  end

  def mon
    __civil[1]
  end
  alias month mon

  def mday
    __civil[2]
  end
  alias day mday

  def wday
    (jd + 1) % 7
  end

  def yday
    jd - Date.__civil_to_jd(year, 1, 1) + 1
  end

  def cwday
    w = wday
    w == 0 ? 7 : w
  end

  def cweek
    __commercial[1]
  end

  def cwyear
    __commercial[0]
  end

  def __commercial
    y = year
    thursday = jd - cwday + 4
    jan1 = Date.__civil_to_jd(y, 1, 1)
    if thursday < jan1
      y -= 1
      jan1 = Date.__civil_to_jd(y, 1, 1)
    elsif thursday >= jan1 + Date.__days_in_year(y)
      y += 1
      jan1 = Date.__civil_to_jd(y, 1, 1)
    end
    [y, (thursday - jan1) / 7 + 1]
  end
  private :__commercial

  def leap?
    Date.gregorian_leap?(year)
  end

  def start
    ITALY.to_f
  end

  def new_start(_start = ITALY)
    self
  end
  alias italy new_start
  alias england new_start
  alias julian new_start
  alias gregorian new_start

  def gregorian?
    true
  end

  def julian?
    false
  end

  def sunday?
    wday == 0
  end

  def monday?
    wday == 1
  end

  def tuesday?
    wday == 2
  end

  def wednesday?
    wday == 3
  end

  def thursday?
    wday == 4
  end

  def friday?
    wday == 5
  end

  def saturday?
    wday == 6
  end

  def to_s
    strftime("%Y-%m-%d")
  end
  alias iso8601 to_s
  alias xmlschema to_s

  # ---- conversions and formats ----

  def to_date
    self
  end

  def to_time
    Time.local(year, mon, mday)
  end

  def strftime(fmt = "%F")
    super(fmt)
  end

  def rfc3339
    strftime("%Y-%m-%dT%H:%M:%S+00:00")
  end

  def rfc2822
    strftime("%a, %-d %b %Y %H:%M:%S +0000")
  end
  alias rfc822 rfc2822

  def httpdate
    strftime("%a, %d %b %Y %H:%M:%S GMT")
  end

  # The Japanese era (its letter and year) from Meiji 6 (1873) on, as JIS X
  # 0301 writes a date; the ISO 8601 date before that, as CRuby does
  JISX0301_ERAS = [
    [2458605, "R", 2019], # 2019-05-01
    [2447535, "H", 1989], # 1989-01-08
    [2424875, "S", 1926], # 1926-12-25
    [2419614, "T", 1912], # 1912-07-30
    [2405160, "M", 1868]  # 1873-01-01 is Meiji 6
  ]

  def jisx0301
    __jisx0301_date
  end

  def __jisx0301_date
    jd = self.jd
    eras = JISX0301_ERAS
    size = eras.size
    i = 0
    while i < size
      era = eras[i]
      if era[0] <= jd
        return "#{era[1]}#{(year - era[2] + 1).to_s.rjust(2, "0")}#{strftime(".%m.%d")}"
      end
      i += 1
    end
    strftime("%Y-%m-%d")
  end
  private :__jisx0301_date

  def asctime
    strftime("%a %b %e %H:%M:%S %Y")
  end
  alias ctime asctime

  # the fraction of a day as seconds and nanoseconds
  def __fraction_parts
    fr = @fr
    return [0, 0] unless fr
    secs = Rational(fr.numerator * 86400, fr.denominator)
    whole = secs.floor
    [whole, ((secs.numerator - whole * secs.denominator) * 1_000_000_000).div(secs.denominator)]
  end
  private :__fraction_parts

  def inspect
    df, sf = __fraction_parts
    "#<#{self.class}: #{self} ((#{jd}j,#{df}s,#{sf}n),+0s,#{ITALY}j)>"
  end

  def marshal_dump
    df, sf = __fraction_parts
    [0, @jd, df, sf, 0, ITALY]
  end

  def marshal_load(a)
    __init_jd(a[1])
    df = a[2]
    sf = a[3]
    if df != 0 || sf != 0
      @fr = Rational(df * 1_000_000_000 + sf, 86400 * 1_000_000_000)
    end
  end

  def infinite?
    false
  end

  def deconstruct_keys(keys)
    h = { year: year, month: month, day: day, yday: yday, wday: wday }
    return h if keys.nil?
    __pick(h, keys)
  end

  def __pick(h, keys)
    unless keys.is_a?(Array)
      raise TypeError, "wrong argument type #{keys.class} (expected Array or nil)"
    end
    picked = {} #: Hash[Symbol, untyped]
    size = keys.size
    i = 0
    while i < size
      k = keys[i]
      picked[k] = h[k] if h.key?(k)
      i += 1
    end
    picked
  end
  private :__pick

  # ---- arithmetic ----

  # DateTime has no + or >> of its own, as in CRuby: it overrides the
  # methods they call here

  # the Date n days later, with the same fraction of a day
  def __plus_days(n)
    self.class.__new_jd(@jd + n, @fr)
  end
  protected :__plus_days

  def +(other)
    case other
    when Integer then __plus_days(other)
    when Rational, Float
      __plus_fraction(other.is_a?(Float) ? Date.__float_r(other, 86_400_000_000_000) : other)
    else
      raise TypeError, "expected numeric"
    end
  end

  # A Date keeps the fraction of a day it is moved by, as CRuby's does
  def __plus_fraction(frac)
    total = Date.__radd(@fr || 0, frac)
    whole = total.floor
    rest = Date.__radd(total, -whole)
    self.class.__new_jd(@jd + whole, rest == 0 ? nil : rest)
  end
  protected :__plus_fraction

  def -(other)
    case other
    when Date then Date.__radd(ajd, -other.ajd)
    when Numeric then self + (-other)
    else raise TypeError, "expected numeric"
    end
  end

  def >>(n)
    y, m, d = __shift_months(n)
    __on_day(Date.__civil_to_jd(y, m, d))
  end

  # the same time of the day jd
  def __on_day(jd)
    self.class.__new_jd(jd, @fr)
  end
  protected :__on_day

  def <<(n)
    raise TypeError, "expected numeric" unless n.is_a?(Numeric)
    self >> -n
  end

  # the day n months later, the last of its month at most; a fraction of a
  # month is floored
  def __shift_months(n)
    raise TypeError, "expected numeric" unless n.is_a?(Numeric)
    y, m, d = __civil
    total = y * 12 + (m - 1) + n.floor
    y = total.div(12)
    m = total % 12 + 1
    dim = Date.__days_in_month(y, m)
    [y, m, d > dim ? dim : d]
  end
  private :__shift_months

  def next_day(n = 1)
    self + n
  end

  def prev_day(n = 1)
    self - n
  end

  def next_month(n = 1)
    self >> n
  end

  def prev_month(n = 1)
    self << n
  end

  def next_year(n = 1)
    self >> (n * 12)
  end

  def prev_year(n = 1)
    self << (n * 12)
  end

  def succ
    self + 1
  end
  alias next succ

  def <=>(other)
    case other
    when Date then ajd <=> other.ajd
    when Infinity
      order = other <=> 0
      order && -order
    when Numeric then ajd <=> other
    else nil
    end
  end

  def ==(other)
    (self <=> other) == 0
  end

  def ===(other)
    case other
    when Date then jd == other.jd
    when Numeric then jd == other
    else nil
    end
  end

  # a DateTime of the same time is eql? too, and has the same hash
  def eql?(other)
    other.is_a?(Date) && self == other
  end

  def hash
    ajd.hash
  end

  def step(limit, by = 1)
    return to_enum(:step, limit, by) unless block_given?
    d = self
    if by > 0
      while d <= limit
        yield d
        d += by
      end
    elsif by < 0
      while d >= limit
        yield d
        d += by
      end
    else
      # CRuby's does not end here either
      while true
        yield d
      end
    end
    self
  end

  def upto(max)
    return to_enum(:upto, max) unless block_given?
    d = self
    while d <= max
      yield d
      d += 1
    end
    self
  end

  def downto(min)
    return to_enum(:downto, min) unless block_given?
    d = self
    while d >= min
      yield d
      d -= 1
    end
    self
  end

  private

  # The time of day, which Time::Strftime reads: the fraction of the day,
  # in UTC. CRuby's Date has hour, min, minute, sec and second as private
  # methods too, and the rest not at all; DateTime answers them all.
  def hour
    __fraction_parts[0] / 3600
  end

  def min
    __fraction_parts[0] % 3600 / 60
  end
  alias minute min

  def sec
    __fraction_parts[0] % 60
  end
  alias second sec

  def nsec
    __fraction_parts[1]
  end

  def utc_offset
    0
  end

  def zone
    "+00:00"
  end

  # the seconds since the Unix epoch, for %s
  def to_i
    (@jd - UNIX_EPOCH_JD) * 86400 + __fraction_parts[0]
  end
end

class Time
  def to_date
    Date.civil(year, mon, mday)
  end
end
