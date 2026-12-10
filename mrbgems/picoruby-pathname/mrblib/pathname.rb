# Pathname, ported from CRuby's (pathname_builtin.rb and pathname.c of
# ruby/ruby, pathname 0.4.0) for "/" as the only separator.
#
# Copyright (C) 1993-2013 Yukihiro Matsumoto. All rights reserved.
#
# Redistribution and use in source and binary forms, with or without
# modification, are permitted provided that the following conditions
# are met:
# 1. Redistributions of source code must retain the above copyright
#    notice, this list of conditions and the following disclaimer.
# 2. Redistributions in binary form must reproduce the above copyright
#    notice, this list of conditions and the following disclaimer in the
#    documentation and/or other materials provided with the distribution.
#
# THIS SOFTWARE IS PROVIDED BY THE AUTHOR AND CONTRIBUTORS ``AS IS'' AND
# ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
# IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
# ARE DISCLAIMED.  IN NO EVENT SHALL THE AUTHOR OR CONTRIBUTORS BE LIABLE
# FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
# DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
# OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
# HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
# LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
# OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF
# SUCH DAMAGE.

class Pathname
  VERSION = "0.4.0"

  attr_reader :path
  protected :path

  def initialize(path)
    unless path.is_a?(String)
      if path.respond_to?(:to_path)
        path = path.to_path
      elsif path.respond_to?(:to_str)
        path = path.to_str
      end
      unless path.is_a?(String)
        raise TypeError, "Pathname.new requires a String, #to_path or #to_str"
      end
    end
    raise ArgumentError, "path name contains null byte" if path.include?("\0")
    @path = path.dup
  end

  def freeze
    super
    @path.freeze
    self
  end

  def ==(other)
    return false unless Pathname === other
    other.path == @path
  end
  alias === ==
  alias eql? ==

  def hash
    @path.hash
  end

  def to_s
    @path.dup
  end
  alias to_path to_s

  def inspect
    "#<#{self.class}:#{@path}>"
  end

  # Compares byte by byte, with "/" before every other byte
  def <=>(other)
    return nil unless Pathname === other
    s1 = @path
    s2 = other.path
    l1 = s1.bytesize
    l2 = s2.bytesize
    i = 0
    while i < l1 && i < l2
      c1 = s1.getbyte(i).to_i
      c2 = s2.getbyte(i).to_i
      c1 = 0 if c1 == 47
      c2 = 0 if c2 == 47
      return c1 < c2 ? -1 : 1 if c1 != c2
      i += 1
    end
    return 1 if i < l1
    return -1 if i < l2
    0
  end

  def sub(pattern, *replacement, &block)
    if replacement.size == 1
      repl = replacement[0] #: untyped
      self.class.new(@path.sub(pattern, repl))
    elsif replacement.empty? && block
      self.class.new(@path.sub(pattern, &block))
    else
      raise ArgumentError, "wrong number of arguments (given #{replacement.size + 1}, expected 1..2)"
    end
  end

  # The extension is found as File.extname finds it
  def sub_ext(repl)
    path = @path
    len = path.bytesize
    # the start of the last name
    s = len
    s -= 1 while 0 < s && path.getbyte(s - 1) == 47
    s -= 1 while 0 < s && path.getbyte(s - 1) != 47
    i = s
    i += 1 while i < len && path.getbyte(i) == 46
    dot = -1
    while i < len
      c = path.getbyte(i)
      break if c == 47
      dot = i if c == 46
      i += 1
    end
    if dot < 0
      self.class.new(path + repl)
    else
      self.class.new((path.byteslice(0, dot) || "") + repl)
    end
  end

  def root?
    path = @path
    len = path.bytesize
    return false if len == 0
    i = 0
    i += 1 while i < len && path.getbyte(i) == 47
    i == len
  end

  def absolute?
    @path.getbyte(0) == 47
  end

  def relative?
    !absolute?
  end

  def mkpath(mode: nil)
    path = @path == '/' ? @path : @path.chomp('/')
    stack = [] #: Array[String]
    while !File.directory?(path) && (parent = File.dirname(path)) != path
      stack.push path
      path = parent
    end
    i = stack.size - 1
    while 0 <= i
      dir = stack[i]
      dir = dir == '/' ? dir : dir.chomp('/')
      begin
        if mode
          Dir.mkdir dir, mode
          File.chmod mode, dir
        else
          Dir.mkdir dir
        end
      rescue SystemCallError
        raise unless File.directory?(dir)
      end
      i -= 1
    end
    self
  end

  def cleanpath(consider_symlink=false)
    if consider_symlink
      cleanpath_conservative
    else
      cleanpath_aggressive
    end
  end

  def parent
    self + '..'
  end

  def mountpoint?
    begin
      stat1 = self.lstat
      stat2 = self.parent.lstat
      stat1.dev != stat2.dev || stat1.ino == stat2.ino
    rescue SystemCallError
      false
    end
  end

  def each_filename
    return to_enum(:each_filename) unless block_given?
    names = split_names(@path)[1]
    i = 0
    size = names.size
    while i < size
      yield names[i]
      i += 1
    end
    nil
  end

  def descend
    return to_enum(:descend) unless block_given?
    vs = ascend_list
    i = vs.size - 1
    while 0 <= i
      yield vs[i]
      i -= 1
    end
    nil
  end

  def ascend
    return to_enum(:ascend) unless block_given?
    vs = ascend_list
    i = 0
    size = vs.size
    while i < size
      yield vs[i]
      i += 1
    end
    nil
  end

  def +(other)
    other = Pathname.new(other) unless Pathname === other
    Pathname.new(plus(@path, other.path))
  end
  alias / +

  def join(*args)
    return self if args.empty?
    result = args.pop
    result = Pathname.new(result) unless Pathname === result
    return result if result.absolute?
    i = args.size - 1
    while 0 <= i
      arg = args[i]
      arg = Pathname.new(arg) unless Pathname === arg
      result = arg + result
      return result if result.absolute?
      i -= 1
    end
    self + result
  end

  def children(with_directory=true)
    path = @path
    with_directory = false if path == '.'
    names = Dir.children(path)
    result = [] #: Array[Pathname]
    i = 0
    size = names.size
    while i < size
      name = names[i]
      result << self.class.new(with_directory ? File.join(path, name) : name)
      i += 1
    end
    result
  end

  def each_child(with_directory=true)
    result = children(with_directory)
    return result.each unless block_given?
    i = 0
    size = result.size
    while i < size
      yield result[i]
      i += 1
    end
    result
  end

  def relative_path_from(base_directory)
    base_directory = Pathname.new(base_directory) unless base_directory.is_a?(Pathname)
    dest_directory = self.cleanpath.path
    base_directory = base_directory.cleanpath.path
    dest_prefix = dest_directory
    dest_names = [] #: Array[String]
    while r = chop_basename(dest_prefix)
      dest_prefix, basename = r
      dest_names.unshift basename if basename != '.'
    end
    base_prefix = base_directory
    base_names = [] #: Array[String]
    while r = chop_basename(base_prefix)
      base_prefix, basename = r
      base_names.unshift basename if basename != '.'
    end
    unless same_paths?(dest_prefix, base_prefix)
      raise ArgumentError, "different prefix: #{dest_prefix.inspect} and #{base_directory.inspect}"
    end
    while !dest_names.empty? &&
          !base_names.empty? &&
          same_paths?(dest_names.first, base_names.first)
      dest_names.shift
      base_names.shift
    end
    if base_names.include? '..'
      raise ArgumentError, "base_directory has ..: #{base_directory.inspect}"
    end
    relpath_names = Array.new(base_names.size, '..') + dest_names
    if relpath_names.empty?
      Pathname.new('.')
    else
      Pathname.new(File.join(*relpath_names))
    end
  end

  private

  def same_paths?(a, b)
    a == b
  end

  def has_separator?(path)
    path.include?("/")
  end

  # [the part before the last name, the last name], or nil when the path
  # has no name (it is empty, or only separators)
  def chop_basename(path)
    e = path.bytesize
    e -= 1 while 0 < e && path.getbyte(e - 1) == 47
    return nil if e == 0
    b = e
    b -= 1 while 0 < b && path.getbyte(b - 1) != 47
    [path.byteslice(0, b) || "", path.byteslice(b, e - b) || ""]
  end

  # [the leading separators, the names]
  def split_names(path)
    len = path.bytesize
    i = 0
    i += 1 while i < len && path.getbyte(i) == 47
    pre = path.byteslice(0, i) || ""
    names = [] #: Array[String]
    while i < len
      s = i
      i += 1 while i < len && path.getbyte(i) != 47
      names << (path.byteslice(s, i - s) || "")
      i += 1 while i < len && path.getbyte(i) == 47
    end
    [pre, names]
  end

  def has_trailing_separator?(path)
    len = path.bytesize
    e = len
    e -= 1 while 0 < e && path.getbyte(e - 1) == 47
    0 < e && e < len
  end

  def add_trailing_separator(path)
    return path if path.empty? || path.getbyte(path.bytesize - 1) == 47
    path + "/"
  end

  def del_trailing_separator(path)
    len = path.bytesize
    e = len
    e -= 1 while 0 < e && path.getbyte(e - 1) == 47
    e = 1 if e == 0 && 0 < len
    return path if e == len
    path.byteslice(0, e) || ""
  end

  # self and its parents, from self up
  def ascend_list
    path = @path
    result = [self] #: Array[Pathname]
    while r = chop_basename(path)
      path = r[0]
      break if path.empty?
      result << self.class.new(del_trailing_separator(path))
    end
    result
  end

  def prepend_prefix(prefix, relpath)
    if relpath.empty?
      File.dirname(prefix)
    elsif has_separator?(prefix)
      add_trailing_separator(File.dirname(prefix)) + relpath
    else
      prefix + relpath
    end
  end

  def cleanpath_aggressive
    path = @path
    names = [] #: Array[String]
    pre = path
    while r = chop_basename(pre)
      pre, base = r
      case base
      when '.'
      when '..'
        names.unshift base
      else
        if names[0] == '..'
          names.shift
        else
          names.unshift base
        end
      end
    end
    if has_separator?(File.basename(pre))
      names.shift while names[0] == '..'
    end
    self.class.new(prepend_prefix(pre, File.join(*names)))
  end

  def cleanpath_conservative
    path = @path
    names = [] #: Array[String]
    pre = path
    while r = chop_basename(pre)
      pre, base = r
      names.unshift base if base != '.'
    end
    if has_separator?(File.basename(pre))
      names.shift while names[0] == '..'
    end
    if names.empty?
      self.class.new(File.dirname(pre))
    else
      if names.last != '..' && File.basename(path) == '.'
        names << '.'
      end
      result = prepend_prefix(pre, File.join(*names))
      last = names.last
      if last != '.' && last != '..' && has_trailing_separator?(path)
        self.class.new(add_trailing_separator(result))
      else
        self.class.new(result)
      end
    end
  end

  def plus(path1, path2)
    prefix2 = path2
    index_list2 = [] #: Array[Integer]
    basename_list2 = [] #: Array[String]
    while r2 = chop_basename(prefix2)
      prefix2, basename2 = r2
      index_list2.unshift prefix2.bytesize
      basename_list2.unshift basename2
    end
    return path2 if prefix2 != ''
    prefix1 = path1
    while true
      while !basename_list2.empty? && basename_list2.first == '.'
        index_list2.shift
        basename_list2.shift
      end
      break unless r1 = chop_basename(prefix1)
      prefix1, basename1 = r1
      next if basename1 == '.'
      if basename1 == '..' || basename_list2.empty? || basename_list2.first != '..'
        prefix1 = prefix1 + basename1
        break
      end
      index_list2.shift
      basename_list2.shift
    end
    r1 = chop_basename(prefix1)
    if !r1 && (r1 = has_separator?(File.basename(prefix1)))
      while !basename_list2.empty? && basename_list2.first == '..'
        index_list2.shift
        basename_list2.shift
      end
    end
    if !basename_list2.empty?
      first = index_list2.first.to_i
      suffix2 = path2.byteslice(first, path2.bytesize - first) || ""
      r1 ? File.join(prefix1, suffix2) : prefix1 + suffix2
    else
      r1 ? prefix1 : File.dirname(prefix1)
    end
  end
end

class Pathname    # * File *
  # The arguments go to File as they are: what File takes is the build's
  def each_line(*args, **opts, &block)
    file = File #: untyped
    if opts.empty?
      file.foreach(@path, *args, &block)
    else
      file.foreach(@path, *args, **opts, &block)
    end
  end
  def read(*args, **opts)
    file = File #: untyped
    if opts.empty?
      file.read(@path, *args)
    else
      file.read(@path, *args, **opts)
    end
  end
  def binread(*args)
    file = File #: untyped
    file.binread(@path, *args)
  end
  def readlines(*args, **opts)
    file = File #: untyped
    if opts.empty?
      file.readlines(@path, *args)
    else
      file.readlines(@path, *args, **opts)
    end
  end
  def sysopen(*args)
    file = File #: untyped
    file.sysopen(@path, *args)
  end
  def write(*args, **opts)
    file = File #: untyped
    if opts.empty?
      file.write(@path, *args)
    else
      file.write(@path, *args, **opts)
    end
  end
  def binwrite(*args, **opts)
    file = File #: untyped
    if opts.empty?
      file.binwrite(@path, *args)
    else
      file.binwrite(@path, *args, **opts)
    end
  end
  def atime() File.atime(@path) end
  def birthtime() File.birthtime(@path) end
  def ctime() File.ctime(@path) end
  def mtime() File.mtime(@path) end
  def chmod(mode) File.chmod(mode, @path) end
  def lchmod(mode) File.lchmod(mode, @path) end
  def chown(owner, group) File.chown(owner, group, @path) end
  def lchown(owner, group) File.lchown(owner, group, @path) end
  def fnmatch(pattern, ...) File.fnmatch(pattern, @path, ...) end
  def fnmatch?(pattern, ...) File.fnmatch?(pattern, @path, ...) end
  def ftype() File.ftype(@path) end
  def make_link(old) File.link(old, @path) end
  def open(*args, **opts, &block)
    file = File #: untyped
    if opts.empty?
      file.open(@path, *args, &block)
    else
      file.open(@path, *args, **opts, &block)
    end
  end
  def readlink() self.class.new(File.readlink(@path)) end
  def rename(to) File.rename(@path, to) end
  def stat() File.stat(@path) end
  def lstat() File.lstat(@path) end
  def make_symlink(old) File.symlink(old, @path) end
  def truncate(length) File.truncate(@path, length) end
  def utime(atime, mtime) File.utime(atime, mtime, @path) end
  def lutime(atime, mtime) File.lutime(atime, mtime, @path) end
  def basename(...) self.class.new(File.basename(@path, ...)) end
  def dirname() self.class.new(File.dirname(@path)) end
  def extname() File.extname(@path) end
  def expand_path(...) self.class.new(File.expand_path(@path, ...)) end
  def split()
    array = File.split(@path)
    raise TypeError, 'wrong argument type nil (expected Array)' unless Array === array
    [self.class.new(array[0]), self.class.new(array[1])]
  end
  def realpath(...) self.class.new(File.realpath(@path, ...)) end
  def realdirpath(...) self.class.new(File.realdirpath(@path, ...)) end
end

class Pathname    # * FileTest *
  def blockdev?() FileTest.blockdev?(@path) end
  def chardev?() FileTest.chardev?(@path) end
  def empty?
    if FileTest.directory?(@path)
      Dir.empty?(@path)
    else
      # File.empty?, which is File.zero? by another name
      FileTest.zero?(@path)
    end
  end
  def executable?() FileTest.executable?(@path) end
  def executable_real?() FileTest.executable_real?(@path) end
  def exist?() FileTest.exist?(@path) end
  def grpowned?() FileTest.grpowned?(@path) end
  def directory?() FileTest.directory?(@path) end
  def file?() FileTest.file?(@path) end
  def pipe?() FileTest.pipe?(@path) end
  def socket?() FileTest.socket?(@path) end
  def owned?() FileTest.owned?(@path) end
  def readable?() FileTest.readable?(@path) end
  def world_readable?() File.world_readable?(@path) end
  def readable_real?() FileTest.readable_real?(@path) end
  def setuid?() FileTest.setuid?(@path) end
  def setgid?() FileTest.setgid?(@path) end
  def size() FileTest.size(@path) end
  def size?() FileTest.size?(@path) end
  def sticky?() FileTest.sticky?(@path) end
  def symlink?() FileTest.symlink?(@path) end
  def writable?() FileTest.writable?(@path) end
  def world_writable?() File.world_writable?(@path) end
  def writable_real?() FileTest.writable_real?(@path) end
  def zero?() FileTest.zero?(@path) end
end

class Pathname    # * Dir *
  def self.glob(*args, **kwargs)
    dir = Dir #: untyped
    list = dir.glob(*args, **kwargs) #: Array[String]
    i = 0
    size = list.size
    if block_given?
      while i < size
        yield self.new(list[i])
        i += 1
      end
      nil
    else
      result = [] #: Array[Pathname]
      while i < size
        result << self.new(list[i])
        i += 1
      end
      result
    end
  end

  def glob(*args, **kwargs)
    dir = Dir #: untyped
    list = dir.glob(*args, **kwargs, base: @path) #: Array[String]
    i = 0
    size = list.size
    if block_given?
      while i < size
        yield self + list[i]
        i += 1
      end
      nil
    else
      result = [] #: Array[Pathname]
      while i < size
        result << self + list[i]
        i += 1
      end
      result
    end
  end

  def self.getwd() self.new(Dir.getwd) end
  def self.pwd() self.new(Dir.getwd) end

  def entries
    list = Dir.entries(@path)
    result = [] #: Array[Pathname]
    i = 0
    size = list.size
    while i < size
      result << self.class.new(list[i])
      i += 1
    end
    result
  end

  def each_entry
    return to_enum(:each_entry) unless block_given?
    list = Dir.entries(@path)
    i = 0
    size = list.size
    while i < size
      yield self.class.new(list[i])
      i += 1
    end
    nil
  end

  def mkdir(...) Dir.mkdir(@path, ...) end
  def rmdir() Dir.rmdir(@path) end
  def opendir(&block)
    dir = Dir #: untyped
    dir.open(@path, &block)
  end
end

class Pathname    # * mixed *
  def unlink()
    if File.directory?(@path) && !File.symlink?(@path)
      Dir.unlink @path
    else
      File.unlink @path
    end
  end
  alias delete unlink
end

# Kernel#Pathname and Kernel.Pathname, each defined (not by module_function,
# which AOT-compiled defs do not see)
module Kernel
  def Pathname(path)
    return path if Pathname === path
    Pathname.new(path)
  end

  def self.Pathname(path)
    return path if Pathname === path
    Pathname.new(path)
  end
end
