# CRuby's openssl, the parts over Mbed TLS: OpenSSL::Digest over the
# Digest classes of picoruby-digest, HMAC and PBKDF2 over them in Ruby,
# OpenSSL::Cipher over the AES-CBC and AES-GCM ciphers of MbedTLS::Cipher,
# and the comparisons and random bytes.
module OpenSSL
  class OpenSSLError < StandardError; end

  # Whether a and b are the same bytes, in a time that depends on their
  # length alone; they must be of one length
  def self.fixed_length_secure_compare(a, b)
    raise ArgumentError, "inputs must be of equal length" unless a.bytesize == b.bytesize
    r = 0
    i = 0
    n = a.bytesize
    while i < n
      x = a.getbyte(i) #: Integer
      y = b.getbyte(i) #: Integer
      r |= x ^ y
      i += 1
    end
    r == 0
  end

  # The same for Strings of any lengths: their hashes are compared first
  def self.secure_compare(a, b)
    hashed_a = Digest::SHA256.digest(a)
    hashed_b = Digest::SHA256.digest(b)
    fixed_length_secure_compare(hashed_a, hashed_b) && a == b
  end

  module Random
    def self.random_bytes(n)
      ::Random.urandom(n)
    end
  end

  # A digest named by its algorithm, "SHA256", as OpenSSL names it, or by
  # its class: OpenSSL::Digest::SHA256. A Digest::Class of picoruby-digest,
  # so it has the methods of Digest::Instance.
  class Digest < ::Digest::Class
    class DigestError < OpenSSLError; end

    # The algorithms, by the name OpenSSL gives each
    ALGORITHMS = {
      "MD5" => ::Digest::MD5,
      "SHA1" => ::Digest::SHA1,
      "SHA256" => ::Digest::SHA256,
      "SHA384" => ::Digest::SHA384,
      "SHA512" => ::Digest::SHA512,
    }

    # OpenSSL::Digest.digest("SHA256", data) names the algorithm first;
    # OpenSSL::Digest::SHA256.digest(data) has it in the class
    def self.digest(*args)
      __new_for(args).digest(args[-1])
    end

    def self.hexdigest(*args)
      __new_for(args).hexdigest(args[-1])
    end

    def self.base64digest(*args)
      __new_for(args).base64digest(args[-1])
    end

    def self.__new_for(args)
      equal?(OpenSSL::Digest) ? new(args[0]) : new # steep:ignore InsufficientPositionalArguments
    end

    # "sha256", "SHA-256" and "SHA256" are one algorithm
    def self.__name(name)
      name.to_s.upcase.delete("-")
    end

    attr_reader :name

    # name is an algorithm name or another OpenSSL::Digest, whose
    # algorithm this takes; data, when given, is the first input
    def initialize(name, data = nil)
      name = name.name if name.is_a?(OpenSSL::Digest)
      @name = Digest.__name(name)
      impl = ALGORITHMS[@name]
      raise DigestError, "unsupported digest algorithm: #{name}" unless impl
      @md = impl.new
      update(data) if data
    end

    # A copy goes on from where this one is, apart from it
    def initialize_copy(other)
      super
      @md = @md.dup
    end

    def update(str)
      @md.update(str)
      self
    end

    def reset
      @md.reset
      self
    end

    def digest_length
      @md.digest_length
    end

    def block_length
      @md.block_length
    end

    private def finish
      @md.__send__(:finish)
    end

    class MD5 < Digest
      def initialize(data = nil)
        super("MD5", data)
      end
    end

    class SHA1 < Digest
      def initialize(data = nil)
        super("SHA1", data)
      end
    end

    class SHA256 < Digest
      def initialize(data = nil)
        super("SHA256", data)
      end
    end

    class SHA384 < Digest
      def initialize(data = nil)
        super("SHA384", data)
      end
    end

    class SHA512 < Digest
      def initialize(data = nil)
        super("SHA512", data)
      end
    end
  end

  # HMAC (RFC 2104) over OpenSSL::Digest, for every algorithm it has
  class HMAC
    def self.digest(digest, key, data)
      new(key, digest).update(data).digest
    end

    def self.hexdigest(digest, key, data)
      new(key, digest).update(data).hexdigest
    end

    def self.base64digest(digest, key, data)
      new(key, digest).update(data).base64digest
    end

    # Each byte of key xor pad
    def self.__xor_pad(key, pad)
      out = ""
      i = 0
      n = key.bytesize
      while i < n
        b = key.getbyte(i) #: Integer
        out << (b ^ pad).chr
        i += 1
      end
      out
    end

    # digest is an algorithm name or an OpenSSL::Digest
    def initialize(key, digest)
      @digest_name = digest.is_a?(Digest) ? digest.name : Digest.new(digest).name
      md = Digest.new(@digest_name)
      block = md.block_length
      key = key.to_s
      key = md.digest(key) if key.bytesize > block
      key += "\0" * (block - key.bytesize)
      @ipad = HMAC.__xor_pad(key, 0x36)
      @opad = HMAC.__xor_pad(key, 0x5c)
      reset
    end

    # A copy goes on from where this one is, apart from it
    def initialize_copy(other)
      super
      @inner = @inner.dup
    end

    # Back to no data
    def reset
      @inner = Digest.new(@digest_name)
      @inner.update(@ipad)
      self
    end

    def update(data)
      @inner.update(data)
      self
    end
    alias << update

    # The MAC of the data so far, which stays: more update goes on from it
    def digest
      outer = Digest.new(@digest_name)
      outer.update(@opad)
      outer.update(@inner.digest)
      outer.digest
    end

    def hexdigest
      ::Digest.hexencode(digest)
    end
    alias to_s hexdigest
    alias inspect hexdigest

    def base64digest
      Base64.strict_encode64(digest)
    end

    # Another HMAC with the same MAC, compared in constant time
    def ==(other)
      return false unless other.is_a?(HMAC)
      a = digest
      b = other.digest
      a.bytesize == b.bytesize && OpenSSL.fixed_length_secure_compare(a, b)
    end
  end

  # PBKDF2 (RFC 8018) over HMAC
  module PKCS5
    # keylen bytes from pass and salt, with iter rounds of HMAC-digest;
    # digest is an algorithm name or an OpenSSL::Digest
    def self.pbkdf2_hmac(pass, salt, iter, keylen, digest)
      raise KDF::KDFError, "PKCS5_PBKDF2_HMAC: invalid iteration count" if iter < 1
      raise ArgumentError, "negative string size (or size too big)" if keylen < 0
      h = HMAC.new(pass, digest)
      out = ""
      block = 1
      while out.bytesize < keylen
        h.reset
        h.update(salt)
        h.update(__be32(block))
        u = h.digest
        t = u
        j = 1
        while j < iter
          h.reset
          h.update(u)
          u = h.digest
          t = __xor(t, u)
          j += 1
        end
        out << t
        block += 1
      end
      out.byteslice(0, keylen) || ""
    end

    def self.pbkdf2_hmac_sha1(pass, salt, iter, keylen)
      pbkdf2_hmac(pass, salt, iter, keylen, "SHA1")
    end

    # n as 4 bytes, big-endian
    def self.__be32(n)
      ((n >> 24) & 0xff).chr + ((n >> 16) & 0xff).chr + ((n >> 8) & 0xff).chr + (n & 0xff).chr
    end

    # a xor b, byte by byte; one length
    def self.__xor(a, b)
      out = ""
      i = 0
      n = a.bytesize
      while i < n
        x = a.getbyte(i) #: Integer
        y = b.getbyte(i) #: Integer
        out << (x ^ y).chr
        i += 1
      end
      out
    end
  end

  module KDF
    class KDFError < OpenSSLError; end

    def self.pbkdf2_hmac(pass, salt:, iterations:, length:, hash:)
      PKCS5.pbkdf2_hmac(pass, salt, iterations, length, hash)
    end
  end

  # The ciphers of MbedTLS::Cipher: AES-128, -192 and -256 in CBC and GCM.
  # The input is collected and enciphered by final, since Mbed TLS wants
  # the key, the IV and the additional data before any input, and the
  # callers of OpenSSL set the tag and the additional data in either
  # order; update answers "" and final the whole output.
  class Cipher
    class CipherError < OpenSSLError; end
    class AuthTagError < CipherError; end

    # The names, lowercase, as OpenSSL lists them
    def self.ciphers
      names = MbedTLS::Cipher.ciphers
      out = [] #: Array[String]
      i = 0
      n = names.size
      while i < n
        out << names[i].downcase
        i += 1
      end
      out
    end

    attr_reader :name, :key_len, :iv_len

    # name is a cipher name in either case: "aes-256-gcm", "AES-128-CBC"
    def initialize(name)
      @name = name.to_s.upcase
      raise CipherError, "unsupported cipher algorithm: #{name}" unless MbedTLS::Cipher.ciphers.include?(@name)
      @gcm = @name.end_with?("-GCM")
      @key_len = @name.split("-")[1].to_i / 8
      @iv_len = @gcm ? 12 : 16
      @encrypt = true
      @key = nil
      # @iv: the IV of the next final; @set_iv: the one iv= gave, for reset
      @iv = nil
      @set_iv = nil
      # A GCM final used the IV, and no other IV is set yet
      @spent = false
      @data = ""
      @auth_data = ""
      @auth_tag = nil
      @tag = nil
    end

    # Bytes per block: 16 for CBC; 1 for GCM, a stream mode
    def block_size
      @gcm ? 1 : 16
    end

    def authenticated?
      @gcm
    end

    def encrypt
      @encrypt = true
      self
    end

    def decrypt
      @encrypt = false
      self
    end

    # Back to no input and to the IV that iv= gave; the key stays. A GCM
    # IV that a final used stays used, as in OpenSSL.
    def reset
      @data = ""
      @iv = @set_iv
      self
    end

    def key=(key)
      raise ArgumentError, "key must be #{@key_len} bytes" unless key.bytesize == @key_len
      @key = key
    end

    def iv=(iv)
      raise ArgumentError, "iv must be #{@iv_len} bytes" unless iv.bytesize == @iv_len
      @set_iv = iv
      @spent = false
      @iv = iv
    end

    def random_key
      self.key = ::Random.urandom(@key_len)
    end

    def random_iv
      self.iv = ::Random.urandom(@iv_len)
    end

    # GCM only: data that is authenticated with the input but not
    # enciphered; final takes it, so it may come before or after the tag
    def auth_data=(data)
      raise CipherError, "AEAD not supported by this cipher" unless @gcm
      @auth_data = data
    end

    # GCM decryption: the tag of the encryption, which final checks; 1 to
    # 16 bytes, as OpenSSL takes
    def auth_tag=(tag)
      raise CipherError, "AEAD not supported by this cipher" unless @gcm
      size = tag.bytesize
      raise CipherError, "unable to set AEAD tag: invalid tag" if size < 1 || 16 < size
      @auth_tag = tag
    end

    # GCM encryption, after final: the tag, len bytes of its 16
    def auth_tag(len = 16)
      tag = @tag
      raise CipherError, "retrieving the authentication tag failed" unless tag
      tag.byteslice(0, len) || ""
    end

    # CBC pads with PKCS#7 as OpenSSL does by default; Mbed TLS gives this
    # build no way to turn it off
    def padding=(pad)
      raise CipherError, "padding cannot be turned off: Mbed TLS pads with PKCS#7" if pad == 0
      pad
    end

    # Collects the input for final and answers ""
    def update(data)
      __check_iv
      @data << data
      __no_bytes
    end
    alias << update

    # A new empty String of bytes, which what final gives can be added to
    def __no_bytes
      s = ""
      # mruby/c has no encodings
      s.force_encoding("ASCII-8BIT") if s.respond_to?(:force_encoding)
      s
    end

    # A GCM IV serves one message: after a final, another IV must be set,
    # as OpenSSL asks. A reused GCM IV gives away the plaintexts.
    def __check_iv
      raise CipherError, "cipher operation failed: the IV is used; set another IV" if @spent
    end

    # The whole output. CBC goes on from its last block, as in OpenSSL: the
    # next final takes the last block of the ciphertext as its IV.
    def final
      __check_iv
      key = @key
      raise CipherError, "key not set" unless key
      c = MbedTLS::Cipher.new(@name) # steep:ignore ArgumentTypeMismatch
      @encrypt ? c.encrypt : c.decrypt
      c.key = key
      c.iv = @iv || ("\0" * @iv_len)
      c.update_ad(@auth_data) if @gcm
      data = @data
      @data = ""
      out = data.empty? ? __no_bytes : c.update(data)
      begin
        out += c.finish
      rescue RuntimeError => e
        raise CipherError, "cipher final failed: #{e.message}"
      end
      if @gcm
        if @encrypt
          @tag = c.write_tag
        else
          tag = @auth_tag
          ok = begin
            tag && c.check_tag(tag)
          rescue RuntimeError
            # Mbed TLS takes no tag shorter than 4 bytes
            false
          end
          raise AuthTagError, "AEAD authentication tag verification failed" unless ok
        end
        @spent = true
      else
        last = @encrypt ? out : data
        size = last.bytesize
        @iv = last.byteslice(size - 16, 16) if 16 <= size
      end
      out
    end
  end
end
