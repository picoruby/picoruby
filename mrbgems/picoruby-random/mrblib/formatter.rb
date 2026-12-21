# Random::Formatter gives random values in some formats, as the formatter of
# CRuby does. A class that extends it must have gen_random(size), which
# returns a String of size random bytes.
#
# Random extends it without require. Its bytes come from Random.urandom, not
# from the seeded generator, so a key does not repeat after a reset.
class Random
  module Formatter
    # A String of size random bytes. The default size is 16.
    def random_bytes(size = nil)
      gen_random(size || 16)
    end

    # A String of 2 * size hexadecimal digits. The default size is 16.
    def hex(size = nil)
      bytes = random_bytes(size)
      hex = ""
      i = 0
      while i < bytes.bytesize
        byte = bytes.getbyte(i).to_i
        hex << "0" if byte < 16
        hex << byte.to_s(16)
        i += 1
      end
      hex
    end

    # A version 4 UUID (RFC 9562), such as
    # "2d931510-d99f-494a-8c67-87feb05e1594"
    def uuid
      hex = hex(16)
      # The version is 4. The variant is 10 in the 2 high bits.
      variant = "89ab"[hex[16, 1].to_i(16) % 4, 1].to_s
      "#{hex[0, 8]}-#{hex[8, 4]}-4#{hex[13, 3]}-#{variant}#{hex[17, 3]}-#{hex[20, 12]}"
    end
  end

  def self.gen_random(size)
    urandom(size)
  end

  extend Formatter
end
