# StringScanner, as CRuby's strscan: a scan pointer over a String, moved by
# matches anchored at it. The pointer and every offset here are byte
# offsets, as in CRuby. A Regexp runs through Regexp#__smatch of
# picoruby-regexp, which matches at the pointer without searching the rest
# of the String; a String pattern is found byte by byte
# (StringScanner.__bindex in src/strscan.c).
class StringScanner
  class Error < StandardError
  end

  Version = "3.1.9"
  Id = "picoruby-strscan"

  def initialize(string, dup = false, fixed_anchor: false)
    __check_string(string)
    @string = string
    @pos = 0
    @fixed_anchor = fixed_anchor ? true : false
    @prev_pos = 0
    @md = nil
    @mbeg = nil
    @mend = nil
    @failed_re = nil
  end

  attr_reader :string

  def string=(string)
    __check_string(string)
    @string = string
    reset
    string
  end

  def concat(str)
    @string << str
    self
  end
  alias << concat

  def pos
    @pos
  end
  alias pointer pos

  def pos=(n)
    size = @string.bytesize
    n += size if n < 0
    raise RangeError, "index out of range" if n < 0 || size < n
    @pos = n
  end
  alias pointer= pos=

  # the pointer in characters
  def charpos
    @string.byteslice(0, @pos).to_s.size
  end

  def fixed_anchor?
    @fixed_anchor
  end

  def reset
    @pos = 0
    __clear
    self
  end

  def terminate
    @pos = @string.bytesize
    __clear
    self
  end

  def eos?
    @string.bytesize <= @pos
  end

  def rest?
    @pos < @string.bytesize
  end

  def rest
    string = @string
    string.byteslice(@pos, string.bytesize - @pos) || ""
  end

  def rest_size
    size = @string.bytesize - @pos
    size < 0 ? 0 : size
  end

  def beginning_of_line?
    @pos == 0 || @string.getbyte(@pos - 1) == 10
  end
  alias bol? beginning_of_line?

  # ---- matches at the pointer ----

  def scan(pattern)
    __scan(pattern, true, true, true) #: String?
  end

  def skip(pattern)
    __scan(pattern, true, false, true) #: Integer?
  end

  def match?(pattern)
    __scan(pattern, false, false, true) #: Integer?
  end

  def check(pattern)
    __scan(pattern, false, true, true) #: String?
  end

  def scan_full(pattern, advance, return_string)
    __scan(pattern, advance, return_string, true)
  end

  # ---- matches anywhere after the pointer ----

  def scan_until(pattern)
    __scan(pattern, true, true, false) #: String?
  end

  def skip_until(pattern)
    __scan(pattern, true, false, false) #: Integer?
  end

  def exist?(pattern)
    __scan(pattern, false, false, false) #: Integer?
  end

  def check_until(pattern)
    __scan(pattern, false, true, false) #: String?
  end

  def search_full(pattern, advance, return_string)
    __scan(pattern, advance, return_string, false)
  end

  # ---- a character or a byte ----

  def getch
    string = @string
    pos = @pos
    size = string.bytesize
    return __clear if size <= pos
    len = __char_len(string, pos, size)
    __set(pos, pos + len)
    @pos = pos + len
    string.byteslice(pos, len)
  end

  def get_byte
    pos = @pos
    return __clear if @string.bytesize <= pos
    __set(pos, pos + 1)
    @pos = pos + 1
    @string.byteslice(pos, 1)
  end

  def scan_byte
    pos = @pos
    return __clear if @string.bytesize <= pos
    __set(pos, pos + 1)
    @pos = pos + 1
    @string.getbyte(pos)
  end

  def peek(len)
    raise ArgumentError, "negative string size (or size too big)" if len < 0
    @string.byteslice(@pos, len) || ""
  end

  def peek_byte
    @string.getbyte(@pos)
  end

  def unscan
    raise Error, "unscan failed: previous match record not exist" unless @mbeg
    @pos = @prev_pos
    __clear
    self
  end

  # An Integer at the pointer, in base 10, or 16 with an optional 0x
  def scan_integer(base: 10)
    if base == 10
      str = scan(/[+-]?\d+/)
      return nil unless str
      return str.to_i
    end
    unless base == 16
      raise ArgumentError, "Unsupported integer base: #{base}, expected 10 or 16"
    end
    str = scan(/[+-]?(?:0x)?[0-9a-fA-F]+/)
    return nil unless str
    negative = str.getbyte(0) == 45
    digits = str
    digits = digits.byteslice(1, digits.bytesize - 1).to_s if negative || str.getbyte(0) == 43
    digits = digits.byteslice(2, digits.bytesize - 2).to_s if digits.getbyte(1) == 120 || digits.getbyte(1) == 88
    n = digits.to_i(16)
    negative ? -n : n
  end

  # ---- the last match ----

  def matched?
    !@mbeg.nil?
  end

  def matched
    mbeg = @mbeg
    return nil unless mbeg
    @string.byteslice(mbeg, (@mend || mbeg) - mbeg)
  end

  def matched_size
    mbeg = @mbeg
    mbeg ? (@mend || mbeg) - mbeg : nil
  end

  def pre_match
    mbeg = @mbeg
    mbeg ? @string.byteslice(0, mbeg) : nil
  end

  def post_match
    mend = @mend
    return nil unless mend
    string = @string
    string.byteslice(mend, string.bytesize - mend)
  end

  def [](i)
    return nil unless @mbeg
    md = @md
    return md[i] if md
    if i.is_a?(Symbol) || i.is_a?(String)
      raise IndexError, "undefined group name reference: #{i}"
    end
    i = i.to_i
    i == 0 || i == -1 ? matched : nil
  end

  def size
    return nil unless @mbeg
    md = @md
    md ? md.size : 1
  end

  def captures
    return nil unless @mbeg
    md = @md
    md ? md.captures : []
  end

  def values_at(*indexes)
    return nil unless @mbeg
    values = [] #: Array[String?]
    size = indexes.size
    i = 0
    while i < size
      values << self[indexes[i]]
      i += 1
    end
    values
  end

  # After a failed match of a Regexp, its names with nil, as in CRuby
  def named_captures
    md = @md
    return md.named_captures if md
    re = @failed_re
    return {} unless re
    captures = {} #: Hash[String, String?]
    names = re.names
    size = names.size
    i = 0
    while i < size
      captures[names[i]] = nil
      i += 1
    end
    captures
  end

  def inspect
    string = @string
    pos = @pos
    size = string.bytesize
    return "#<StringScanner fin>" if size <= pos
    after = string.byteslice(pos, 5).to_s.inspect
    after = "#{after[0, after.size - 1]}...\"" if pos + 5 < size
    return "#<StringScanner #{pos}/#{size} @ #{after}>" if pos == 0
    before = if 5 < pos
      "\"...#{string.byteslice(pos - 5, 5).to_s.inspect[1..-1]}"
    else
      string.byteslice(0, pos).to_s.inspect
    end
    "#<StringScanner #{pos}/#{size} #{before} @ #{after}>"
  end

  private

  # The match of pattern at the pointer (anchored) or after it: the
  # String up to its end, or its size, and the pointer moved there when
  # advance; nil when there is no match.
  def __scan(pattern, advance, return_string, anchored)
    string = @string
    pos = @pos
    if pattern.is_a?(String)
      if anchored
        len = pattern.bytesize
        return __clear unless string.byteslice(pos, len) == pattern
        mbeg = pos
        mend = pos + len
        md = nil
      else
        idx = StringScanner.__bindex(string, pattern, pos)
        return __clear unless idx
        mbeg = idx
        mend = idx + pattern.bytesize
        md = nil
      end
    elsif pattern.is_a?(Regexp)
      md = pattern.__smatch(string, pos, anchored, @fixed_anchor)
      unless md
        __clear
        @failed_re = pattern
        return nil
      end
      offsets = md.byteoffset(0)
      mbeg = offsets[0] #: Integer
      mend = offsets[1] #: Integer
    else
      raise TypeError, "no implicit conversion of #{pattern.class} into String"
    end
    @prev_pos = pos
    @md = md
    @mbeg = mbeg
    @mend = mend
    @failed_re = nil
    @pos = mend if advance
    return_string ? string.byteslice(pos, mend - pos) : mend - pos
  end

  # a match of no group, from mbeg to mend
  def __set(mbeg, mend)
    @prev_pos = @pos
    @md = nil
    @mbeg = mbeg
    @mend = mend
    @failed_re = nil
  end

  # no last match; nil, as a failed scan answers
  def __clear
    @md = nil
    @mbeg = nil
    @mend = nil
    @failed_re = nil
    nil
  end

  def __check_string(string)
    return if string.is_a?(String)
    name = string.nil? ? "nil" : string.class.to_s
    raise TypeError, "no implicit conversion of #{name} into String"
  end

  # The bytes of the character at pos, as CRuby reads it: one for a
  # binary String, or for a byte that does not start a whole, well-formed
  # character of UTF-8
  def __char_len(string, pos, size)
    b = string.getbyte(pos) || 0
    return 1 if b < 0xC2 || 0xF4 < b || string.__binary?
    len = b < 0xE0 ? 2 : (b < 0xF0 ? 3 : 4)
    return 1 if size < pos + len
    # the second byte is narrower after E0, ED, F0 and F4
    lo = 0x80
    hi = 0xBF
    if b == 0xE0
      lo = 0xA0
    elsif b == 0xED
      hi = 0x9F
    elsif b == 0xF0
      lo = 0x90
    elsif b == 0xF4
      hi = 0x8F
    end
    c = string.getbyte(pos + 1) || 0
    return 1 if c < lo || hi < c
    i = 2
    while i < len
      c = string.getbyte(pos + i) || 0
      return 1 if c < 0x80 || 0xBF < c
      i += 1
    end
    len
  end
end
