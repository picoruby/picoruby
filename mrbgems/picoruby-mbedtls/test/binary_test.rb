# The digests, the MACs, the signatures and what the ciphers give are
# bytes: an index into them does not count UTF-8 characters
class BinaryTest < Picotest::Test
  NO_ENCODINGS = "mruby/c has no encodings"

  def assert_binary(str)
    assert_equal(Encoding::BINARY, str.encoding)
    assert_equal(str.bytesize, str.size)
  end

  def test_digest
    skip NO_ENCODINGS if RUBY_ENGINE == "mruby/c"
    digest = MbedTLS::Digest.new(:sha256)
    digest.update("a")
    assert_binary(digest.finish)
  end

  def test_hmac
    skip NO_ENCODINGS if RUBY_ENGINE == "mruby/c"
    hmac = MbedTLS::HMAC.new("key", "sha256")
    hmac.update("a")
    assert_binary(hmac.digest)
  end

  def test_cmac
    skip NO_ENCODINGS if RUBY_ENGINE == "mruby/c"
    cmac = MbedTLS::CMAC.new("0123456789abcdef", "AES")
    cmac.update("a")
    assert_binary(cmac.digest)
  end

  def test_cipher
    skip NO_ENCODINGS if RUBY_ENGINE == "mruby/c"
    cipher = MbedTLS::Cipher.new("AES-256-GCM")
    cipher.encrypt
    cipher.key = "12345678901234567890123456789012"
    cipher.iv = "1234567890ab"
    cipher.update_ad("")
    assert_binary(cipher.update("some text"))
    assert_binary(cipher.finish)
    assert_binary(cipher.write_tag)
  end

  def test_no_tag
    skip NO_ENCODINGS if RUBY_ENGINE == "mruby/c"
    cipher = MbedTLS::Cipher.new("AES-256-CBC")
    cipher.encrypt
    cipher.key = "12345678901234567890123456789012"
    cipher.iv = "1234567890abcdef"
    cipher.update("some text")
    cipher.finish
    tag = cipher.write_tag
    assert_equal("", tag)
    assert_binary(tag)
  end
end
