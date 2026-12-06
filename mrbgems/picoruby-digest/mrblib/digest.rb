# CRuby's Digest (digest, digest/md5, digest/sha1, digest/sha2) over
# MbedTLS::Digest. Each instance keeps one MbedTLS::Digest; digest without
# a bang ends a dup of it, so the input can go on afterwards, as in CRuby.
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

  class Base
    def self.digest(str)
      new.digest(str)
    end

    def self.hexdigest(str)
      new.hexdigest(str)
    end

    def self.base64digest(str)
      new.base64digest(str)
    end

    def initialize
      @md = MbedTLS::Digest.new(__algorithm)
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

    def <<(str)
      update(str)
    end

    # The hash of the input so far, which stays: more update goes on from
    # it. With str, the hash of str alone, and no input after.
    def digest(str = nil)
      if str
        reset
        update(str)
        return digest!
      end
      @md.dup.finish
    end

    # The hash of the input so far; no input after
    def digest!
      value = @md.finish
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

    def to_s
      hexdigest
    end

    def inspect
      "#<#{self.class}: #{hexdigest}>"
    end

    # A String is a hexdigest; another digest compares its hash
    def ==(other)
      if other.is_a?(Base)
        digest == other.digest
      elsif other.is_a?(String)
        hexdigest == other
      else
        false
      end
    end

    # The size of the hash in bytes
    def digest_length
      __lengths[0]
    end

    def length
      digest_length
    end

    def size
      digest_length
    end

    # The size of a block of the algorithm in bytes
    def block_length
      __lengths[1]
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
