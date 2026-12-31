# Regexp and MatchData are implemented in C (src/mruby/regexp.c and
# src/mrubyc/regexp.c). This file holds the option constants and the
# String methods that take a block: mruby/c cannot call a block from
# C, so the loop that yields each match runs here, on byte offsets the
# C side reports. Everything without a block goes straight to C.

class Regexp
  IGNORECASE = 1
  EXTENDED   = 2
  MULTILINE  = 4
  FIXEDENCODING = 16
  NOENCODING    = 32

  # Two Regexps are equal when their source and options are, as in CRuby
  # (the encoding flags are among the options); hash follows. The hash is
  # folded over the bytes of the source: mruby/c has no String#hash.
  def ==(other)
    other.is_a?(Regexp) && source == other.source && options == other.options
  end
  alias eql? ==

  def hash
    src = source
    h = options
    i = 0
    n = src.bytesize
    while i < n
      h = (h * 31 + (src.getbyte(i) || 0)) & 0x3fffffff
      i += 1
    end
    h
  end

  # One Regexp that matches any of the patterns. A String matches
  # itself; a Regexp keeps its own options in an inline option group,
  # as Regexp#to_s writes it. One Regexp alone is returned as it is, and
  # with no pattern the result never matches.
  # A byte regexp (n, or a binary String) that spells a byte past 0x7F
  # among the patterns makes the union an n regexp: CRuby gives it a
  # BINARY encoding instead. An all-ASCII byte regexp reads the same either
  # way, so it leaves the union UTF-8, as in CRuby.
  def self.union(*patterns)
    list = patterns #: Array[untyped]
    list = list[0] if list.size == 1 && list[0].is_a?(Array)
    return Regexp.new("(?!)") if list.empty?
    if list.size == 1
      only = list[0]
      return only if only.is_a?(Regexp)
      list = [only.to_s] if only.is_a?(Symbol)
    end
    source = ""
    bytes = false
    i = 0
    list_size = list.size
    while i < list_size
      pat = list[i]
      source << "|" if 0 < i
      if pat.is_a?(Regexp)
        source << pat.to_s
        bytes = true if pat.__bytes? && pat.__has_high?
      else
        pat = pat.to_str if !pat.is_a?(String) && pat.respond_to?(:to_str)
        unless pat.is_a?(String)
          raise TypeError, "no implicit conversion of #{pat.nil? ? "nil" : pat.class} into String"
        end
        source << Regexp.escape(pat)
        bytes = true if pat.__binary? && pat.__has_high?
      end
      i += 1
    end
    bytes ? Regexp.new(source, "n") : Regexp.new(source)
  end
end

class MatchData
  # [] takes a Range or a start and a length too, over to_a, as Array#[]
  # does; a group number or name stays with the C method.
  alias __aref_group []

  def [](*args)
    list = args #: Array[untyped]
    if list.size == 2
      part = to_a[list[0], list[1]] #: untyped
      return part
    end
    idx = list[0]
    if idx.is_a?(Range)
      part = to_a[idx] #: untyped
      return part
    end
    __aref_group(idx)
  end

  # The text of each group, given by number, name or a Range of numbers. A
  # Range past the last group answers nil for each number past it.
  def values_at(*groups)
    list = groups #: Array[untyped]
    result = [] #: Array[String?]
    all = to_a
    size = all.size
    list_size = list.size
    i = 0
    while i < list_size
      group = list[i]
      if group.is_a?(Range)
        # Range#first raises without a start on mruby; mruby/c has no begin
        from = RUBY_ENGINE == "mruby/c" ? group.first : group.begin
        from = 0 if from.nil?
        to = RUBY_ENGINE == "mruby/c" ? group.last : group.end
        bound = (from.is_a?(Integer) || from.is_a?(Float)) ? to : from
        unless bound.nil? || bound.is_a?(Integer) || bound.is_a?(Float)
          raise TypeError, "no implicit conversion of #{bound.class} into Integer"
        end
        from = from.to_i
        from += size if from < 0
        raise RangeError, "#{group.inspect} out of range" if from < 0
        if to.nil?
          to = size
        else
          to = to.to_i
          to += size if to < 0
          to += 1 unless group.exclude_end?
        end
        while from < to
          result << all[from]
          from += 1
        end
      else
        # the C side of mruby/c takes no Float
        result << self[group.is_a?(Float) ? group.to_i : group]
      end
      i += 1
    end
    result
  end

  # A String pattern of sub or gsub has no named group. Its Regexp is made
  # only when something asks, and a long pattern makes none.
  def names
    return [] if __literal?
    regexp.names
  end

  # {name => text} for every group name, with the text of the last
  # group of that name that took part, or nil
  def named_captures(symbolize_names: false)
    hash = {} #: Hash[String | Symbol, String?]
    list = names
    list_size = list.size
    i = 0
    while i < list_size
      name = list[i]
      hash[symbolize_names ? name.to_sym : name] = self[name]
      i += 1
    end
    hash
  end

  # pattern matching: `in {year:, month:}` reads the named groups
  def deconstruct_keys(keys)
    hash = {} #: Hash[Symbol, String?]
    list = names
    list_size = list.size
    i = 0
    while i < list_size
      name = list[i]
      sym = name.to_sym
      hash[sym] = self[name] if keys.nil? || keys.include?(sym)
      i += 1
    end
    hash
  end

  def deconstruct
    captures
  end
end

class String
  # the String and nil forms of split stay with the VM's own split
  alias __split_str split

  # With a block, each piece is yielded, and the String is the answer.
  def split(*args, &block)
    pattern = args[0] #: untyped
    if pattern.is_a?(Regexp)
      limit = (args[1] || 0) #: Integer
      pieces = __split(pattern, limit)
    else
      pieces = __split_str(*args)
    end
    return pieces unless block
    i = 0
    size = pieces.size
    while i < size
      block.call(pieces[i])
      i += 1
    end
    self
  end
end

class String
  # bytes of the UTF-8 character at byte offset b of str
  def __charlen_at(str, b)
    c = str.getbyte(b) || 0
    return 1 if c < 0xC0
    return 2 if c < 0xE0
    return 3 if c < 0xF0
    4
  end
end

# On the mruby VM $~ belongs to the method scope, as in CRuby, and the
# String methods that publish a match are C (src/mruby/regexp.c): a C
# method writes to the scope that called it, which a Ruby method cannot.
# The forms that run Ruby code, a block or a Hash lookup, are the two
# loops below. C enters them on its own frame, with a proc that owns no
# scope (exec_ruby_loop in src/mruby/regexp.c), so the $~ they write
# passes through to the scope that called sub or gsub, and the block runs
# in the same VM loop as its caller, with no C frame between: a task may
# switch, sleep or pass inside it, which it cannot across a C function.
if RUBY_ENGINE == "mruby"
  class String
    # sub / gsub with a block or a Hash (repl): each match (the first one
    # unless global) is replaced by what the block returns for the matched
    # text, or by the Hash's value for it. The matches are read from a
    # copy, and the receiver must not change while the block runs. $~ is
    # each match as the block runs, and the last one afterwards. With bang
    # the receiver's text is replaced, and the answer is nil when nothing
    # matched; without, a copy is answered then.
    def __sub_loop(re, repl, global, bang)
      src = self.dup
      len = src.bytesize
      result = ""
      pos = 0
      last = 0
      last_md = nil
      while pos <= len
        md = re.__bmatch(src, pos)
        break unless md
        last_md = md
        pair = md.byteoffset(0) #: [Integer, Integer]
        b = pair[0]
        e = pair[1]
        result << src.byteslice(last, b - last).to_s
        matched = md.to_s
        $~ = md
        piece = repl ? repl[matched] : yield(matched)
        result << piece.to_s
        raise RuntimeError, "string modified" unless self == src
        if e == b
          if len <= b
            last = len
            break
          end
          # an empty match: keep one unit (a byte for a match by byte, a
          # character otherwise) and search behind it
          w = md.__bytes? ? 1 : __charlen_at(src, b)
          result << src.byteslice(b, w).to_s
          pos = b + w
          last = pos
        else
          pos = e
          last = e
        end
        break unless global
      end
      $~ = last_md
      return (bang ? nil : dup) unless last_md
      result << src.byteslice(last, len - last).to_s
      bang ? replace(result) : result
    end

    # scan with a block: each match is yielded as the matched text, or as
    # the Array of groups when the pattern has any, with $~ set to it. The
    # matches are read from a copy, which the block cannot change.
    def __scan_loop(re)
      src = self.dup
      len = src.bytesize
      pos = 0
      last_md = nil
      while pos <= len
        md = re.__bmatch(src, pos)
        break unless md
        last_md = md
        pair = md.byteoffset(0) #: [Integer, Integer]
        b = pair[0]
        e = pair[1]
        $~ = md
        caps = md.captures
        yield(caps.empty? ? md[0] : caps)
        if e == b
          break if len <= b
          pos = b + (md.__bytes? ? 1 : __charlen_at(src, b))
        else
          pos = e
        end
      end
      $~ = last_md
      self
    end
  end
end

# On mruby/c $~ is one global variable for the whole program, and the forms
# below run in Ruby over the __bmatch, __sub and __scan primitives.
if RUBY_ENGINE == "mruby/c"
  class Regexp
    # the MatchData of the last match ($~), or one of its groups
    def self.last_match(group = nil)
      md = $~
      return md unless group
      md.nil? ? nil : md[group]
    end
  end

  class String
    # start_with? takes a Regexp too, which must match at the start; $~
    # follows the last Regexp tried, as in CRuby. A String prefix is
    # compared here, since a build may have no start_with? of its own.
    def start_with?(*prefixes)
      i = 0
      n = prefixes.size
      while i < n
        pre = prefixes[i] #: untyped
        if pre.is_a?(Regexp)
          md = pre.__smatch(self, 0, true, true)
          $~ = md
          return true if md
        elsif pre.is_a?(String)
          return true if byteslice(0, pre.bytesize) == pre
        else
          raise TypeError, "no implicit conversion of #{pre.class} into String"
        end
        i += 1
      end
      false
    end

    # The Regexp a pattern argument stands for. A String matches itself.
    def __regexp_for(pattern)
      return pattern if pattern.is_a?(Regexp)
      return Regexp.new(Regexp.escape(pattern)) if pattern.is_a?(String)
      raise TypeError, "wrong argument type #{pattern.class} (expected Regexp)"
    end

    # sub / gsub with a String replacement, a Hash or a block. Returns
    # the new String, or nil when nothing matched.
    def __sub_common(pattern, args, block, global)
      re = __regexp_for(pattern)
      if args.size == 1
        repl = args[0]
        if repl.is_a?(Hash)
          __sub_each(re, global) { |m| repl[m].to_s }
        elsif repl.is_a?(String)
          __sub(re, repl, global)
        else
          raise TypeError, "no implicit conversion of #{repl.class} into String"
        end
      elsif args.empty? && block
        __sub_each(re, global) { |m| block.call(m).to_s }
      else
        raise ArgumentError, "wrong number of arguments (given #{args.size + 1}, expected 2)"
      end
    end

    # Replace each match (the first one unless global) with what the
    # block returns for the matched text. nil when nothing matched. The
    # receiver must not change while the block runs.
    def __sub_each(re, global)
      src = self.dup
      len = src.bytesize
      result = ""
      pos = 0
      last = 0
      matched = false
      last_md = nil
      while pos <= len
        md = re.__bmatch(src, pos)
        break unless md
        matched = true
        last_md = md
        pair = md.byteoffset(0) #: [Integer, Integer]
        b = pair[0]
        e = pair[1]
        result << src.byteslice(last, b - last).to_s
        # the block reads this match through $~, $1, $& as in CRuby
        $~ = md
        result << yield(md.to_s)
        raise RuntimeError, "string modified" unless self == src
        if e == b
          if len <= b
            last = len
            break
          end
          # an empty match: keep one unit (a byte for a match by byte, a
          # character otherwise) and search behind it
          w = md.__bytes? ? 1 : __charlen_at(src, b)
          result << src.byteslice(b, w).to_s
          pos = b + w
          last = pos
        else
          pos = e
          last = e
        end
        break unless global
      end
      $~ = last_md
      return nil unless matched
      result << src.byteslice(last, len - last).to_s
      result
    end

    def sub(pattern, *args, &block)
      __sub_common(pattern, args, block, false) || dup
    end

    def gsub(pattern, *args, &block)
      __sub_common(pattern, args, block, true) || dup
    end

    def sub!(pattern, *args, &block)
      result = __sub_common(pattern, args, block, false)
      return nil unless result
      replace(result)
    end

    def gsub!(pattern, *args, &block)
      result = __sub_common(pattern, args, block, true)
      return nil unless result
      replace(result)
    end

    # Every match: the matched text, or the Array of groups when the
    # pattern has any. With a block each match is yielded instead.
    def scan(pattern, &block)
      re = __regexp_for(pattern)
      return __scan(re) unless block
      # With a block, $~ is each match as it is yielded, as in CRuby. The
      # matches are read from a copy, which the block cannot change.
      src = self.dup
      len = src.bytesize
      pos = 0
      while pos <= len
        md = re.__bmatch(src, pos)
        break unless md
        pair = md.byteoffset(0) #: [Integer, Integer]
        b = pair[0]
        e = pair[1]
        $~ = md
        caps = md.captures
        block.call(caps.empty? ? md[0] : caps)
        if e == b
          break if len <= b
          pos = b + (md.__bytes? ? 1 : __charlen_at(src, b))
        else
          pos = e
        end
      end
      self
    end

    # slice!(regexp, capture = 0) removes the first match, or that group of
    # it, and returns the removed text; nil when nothing matched. Every other
    # form stays with the VM's own slice!, which mruby/c has in its core.
    alias __slice_bang_str slice!

    def slice!(*args)
      re = args[0] #: untyped
      return __slice_bang_str(*args) unless re.is_a?(Regexp)
      raise ArgumentError, "wrong number of arguments (given #{args.size}, expected 1..2)" if 2 < args.size
      group = (args.size == 2 ? args[1] : 0) #: untyped
      md = re.__bmatch(self, 0)
      $~ = md
      return nil unless md
      removed = md[group]
      return nil unless removed
      # [] counts a negative number from the end; byteoffset takes none
      group += md.size if group.is_a?(Integer) && group < 0
      pair = md.byteoffset(group) #: [Integer, Integer]
      b = pair[0]
      e = pair[1]
      replace(byteslice(0, b).to_s + byteslice(e, bytesize - e).to_s)
      removed
    end

    # str[regexp] = value and str[regexp, group] = value: value takes the
    # place of the first match, or of that group of it. Every other form
    # stays with the VM's own []=.
    alias __aset_str []=

    def []=(*args)
      re = args[0] #: untyped
      return __aset_str(*args) unless re.is_a?(Regexp)
      size = args.size
      raise ArgumentError, "wrong number of arguments (given #{size}, expected 2..3)" if size < 2 || 3 < size
      group = (size == 3 ? args[1] : 0) #: untyped
      group = group.to_i if group.is_a?(Float)
      value = args[size - 1] #: untyped
      md = re.__bmatch(self, 0)
      $~ = md
      raise IndexError, "regexp not matched" unless md
      if group.is_a?(Integer) && (group <= -md.size || md.size <= group)
        raise IndexError, "index #{group} out of regexp"
      end
      raise IndexError, "regexp group #{group} not matched" unless md[group]
      raise TypeError, "#{value.class} cannot be converted to String" unless value.is_a?(String)
      # byteoffset takes no negative index
      group += md.size if group.is_a?(Integer) && group < 0
      pair = md.byteoffset(group) #: [Integer, Integer]
      b = pair[0]
      e = pair[1]
      replace(byteslice(0, b).to_s + value + byteslice(e, bytesize - e).to_s)
      value
    end
  end

  # A Symbol matches as the String of its name, as in CRuby.
  class Symbol
    def =~(pattern)
      to_s =~ pattern
    end

    def match(pattern, pos = 0)
      to_s.match(pattern, pos)
    end

    def match?(pattern, pos = 0)
      to_s.match?(pattern, pos)
    end
  end
end
