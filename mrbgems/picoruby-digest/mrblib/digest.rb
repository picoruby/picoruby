# CRuby's Digest (digest, digest/md5, digest/sha1, digest/sha2) over
# MbedTLS::Digest. As in CRuby, Digest::Instance gives the methods over
# update, finish and reset of the class it is in, Digest::Class adds the
# class methods, and Digest::Base is the Digest::Class of the algorithms
# here. A digest without a bang ends a clone, so the input can go on
# afterwards.
module Digest
  HEX = "0123456789abcdef"

  # The bytes of str as lowercase hex
  def self.hexencode(str)
    hex = ''
    bytes = str.bytes
    size = bytes.size
    i = 0
    while i < size
      b = bytes[i]
      hex << HEX[b >> 4].to_s << HEX[b & 15].to_s
      i += 1
    end
    hex
  end

  # The methods of a digest over update, finish (private) and reset, which
  # the class gives
  module Instance
    def update(str)
      raise RuntimeError, "#{self.class} does not implement update()"
    end

    def <<(str)
      update(str)
      self
    end

    def reset
      raise RuntimeError, "#{self.class} does not implement reset()"
    end

    # The hash of the input so far, which stays: more update goes on from
    # it. With str, the hash of str alone, and no input after.
    def digest(str = nil)
      if str
        reset
        update(str)
        return digest!
      end
      clone.__send__(:finish) # steep:ignore NoMethod
    end

    # The hash of the input so far; no input after
    def digest!
      value = finish
      reset
      value
    end

    def hexdigest(str = nil)
      Digest.hexencode(digest(str))
    end

    def hexdigest!
      Digest.hexencode(digest!)
    end

    def base64digest(str = nil)
      Base64.strict_encode64(digest(str))
    end

    def base64digest!
      Base64.strict_encode64(digest!)
    end

    # The content of the file at path as input. The mode is "r", not "rb":
    # mruby-io reads bytes either way, and the File of picoruby-vfs takes
    # no "b" (Littlefs refuses "rb").
    def file(path)
      f = File.open(path, "r")
      begin
        while true
          chunk = f.read(1024)
          break if chunk.nil? || chunk.empty?
          update(chunk)
        end
      ensure
        f.close
      end
      self
    end

    def to_s
      hexdigest
    end

    def inspect
      "#<#{self.class}: #{hexdigest}>"
    end

    # A String is a hexdigest; another digest compares its hash
    def ==(other)
      if other.is_a?(Instance)
        digest == other.digest
      elsif other.is_a?(String)
        hexdigest == other
      else
        false
      end
    end

    # The size of the hash in bytes
    def digest_length
      digest.bytesize
    end

    def length
      digest_length
    end

    def size
      digest_length
    end

    # The size of a block of the algorithm in bytes
    def block_length
      raise RuntimeError, "#{self.class} does not implement block_length()"
    end

    private def finish
      raise RuntimeError, "#{self.class} does not implement finish()"
    end
  end

  class Class
    include Instance

    def self.digest(str, *args)
      new(*args).digest(str) # steep:ignore UnexpectedPositionalArgument
    end

    def self.hexdigest(str, *args)
      new(*args).hexdigest(str) # steep:ignore UnexpectedPositionalArgument
    end

    def self.base64digest(str, *args)
      new(*args).base64digest(str) # steep:ignore UnexpectedPositionalArgument
    end

    def self.file(path, *args)
      new(*args).file(path) # steep:ignore UnexpectedPositionalArgument
    end
  end

  class Base < Class
    def initialize
      @md = MbedTLS::Digest.new(__algorithm)
    end

    # dup and clone copy @md as a reference; the copy takes its own
    def initialize_copy(other)
      super
      @md = @md.dup
    end

    # Back to no input
    def reset
      @md = MbedTLS::Digest.new(__algorithm)
      self
    end

    def update(str)
      @md.update(str)
      self
    end

    def digest_length
      __lengths[0]
    end

    def block_length
      __lengths[1]
    end

    private def finish
      @md.finish
    end

    private def __algorithm
      raise NotImplementedError, "#{self.class} is an abstract class"
    end

    private def __lengths
      [0, 0]
    end
  end

  class MD5 < Base
    private def __algorithm
      :md5
    end

    private def __lengths
      [16, 64]
    end
  end

  class SHA1 < Base
    private def __algorithm
      :sha1
    end

    private def __lengths
      [20, 64]
    end
  end

  class SHA256 < Base
    private def __algorithm
      :sha256
    end

    private def __lengths
      [32, 64]
    end
  end

  class SHA384 < Base
    private def __algorithm
      :sha384
    end

    private def __lengths
      [48, 128]
    end
  end

  class SHA512 < Base
    private def __algorithm
      :sha512
    end

    private def __lengths
      [64, 128]
    end
  end

  # SHA-2 of 256, 384 or 512 bits, chosen when made
  class SHA2 < Base
    def initialize(bitlen = 256)
      unless bitlen == 256 || bitlen == 384 || bitlen == 512
        raise ArgumentError, "unsupported bit length: #{bitlen}"
      end
      @bitlen = bitlen
      super()
    end

    def inspect
      "#<Digest::SHA2:#{@bitlen} #{hexdigest}>"
    end

    private def __algorithm
      case @bitlen
      when 384 then :sha384
      when 512 then :sha512
      else :sha256
      end
    end

    private def __lengths
      @bitlen == 256 ? [32, 64] : [@bitlen / 8, 128]
    end
  end
end
