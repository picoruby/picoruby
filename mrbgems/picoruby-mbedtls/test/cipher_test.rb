require "base64"

class CipherTest < Picotest::Test
  def test_chiphers
    ciphers = MbedTLS::Cipher.ciphers

    assert(ciphers.include?("AES-128-CBC"))
    assert(ciphers.include?("AES-192-CBC"))
    assert(ciphers.include?("AES-128-CBC"))
    assert(ciphers.include?("AES-192-CBC"))
    assert(ciphers.include?("AES-256-CBC"))
    assert(ciphers.include?("AES-128-GCM"))
    assert(ciphers.include?("AES-192-GCM"))
    assert(ciphers.include?("AES-256-GCM"))
  end

  def test_cipher_key
    cipher = MbedTLS::Cipher.new("AES-256-GCM")
    cipher.encrypt
    cipher.key = "12345678901234567890123456789012"
    assert_equal(32, cipher.key_len)
  end

  def test_cipher_iv
    cipher = MbedTLS::Cipher.new("AES-256-GCM")
    cipher.encrypt
    cipher.key = "12345678901234567890123456789012"
    cipher.iv = "1234567890ab"
    assert_equal(12, cipher.iv_len)
  end

  def test_cipher_encrypt
    cipher = MbedTLS::Cipher.new("AES-256-GCM")
    cipher.encrypt
    cipher.key = "12345678901234567890123456789012"
    cipher.iv = "1234567890ab"

    cipher.update_ad("a_a_d")
    ciphertext = cipher.update("Hello, World!") + cipher.finish
    tag = cipher.write_tag

    encrypted = ciphertext + tag
    encrypted_base64 = Base64.strict_encode64(encrypted)

    assert_equal(12, cipher.iv_len)
    assert_equal( "Fhx37n8YaTsckUbtLxHFMcoVmoyWMvCXM4RzLG0=", encrypted_base64)
  end

  def test_cipher_decrypt
    cipher = MbedTLS::Cipher.new("AES-256-GCM")
    cipher.decrypt
    cipher.key = "12345678901234567890123456789012"
    cipher.iv = "1234567890ab"

    cipher.update_ad("a_a_d")
    ciphertext = Base64.decode64("Fhx37n8YaTsckUbtLxHFMcoVmoyWMvCXM4RzLG0=")
    ciphertext = ciphertext[0, ciphertext.length - 16]
    tag = ciphertext[ciphertext.length, 16]

    plaintext = cipher.update(ciphertext) + cipher.finish
    assert_equal("Hello, World!", plaintext)
  end

  # mbedtls has no clone of a cipher context: no copy (issue #614)
  def test_cipher_cannot_be_copied
    cipher = MbedTLS::Cipher.new("AES-256-GCM")
    cipher.encrypt
    cipher.key = "12345678901234567890123456789012"
    assert_raise(TypeError) { cipher.dup }
    assert_raise(TypeError) { cipher.clone } if cipher.respond_to?(:clone)
    assert_equal(32, cipher.key_len)
  end

  # 100 objects each. One that is not released costs more than 30 bytes,
  # and its context more than 200.
  def test_cipher_releases_memory
    skip "the context is in the heap of the VM on FemtoRuby only" unless RUBY_ENGINE == 'mruby/c'
    assert_in_delta(0, heap_growth(:none), 1000)
    assert_in_delta(0, heap_growth(:key), 1000)
    assert_in_delta(0, heap_growth(:encrypt), 1000)
    assert_in_delta(0, heap_growth(:finish_error), 1000)
  end

  # The growth of the used size over 100 objects, after a first round
  def heap_growth(kind)
    require 'picorubyvm'
    make_ciphers(kind)
    before = PicoRubyVM.memory_statistics[:used]
    make_ciphers(kind)
    PicoRubyVM.memory_statistics[:used] - before
  end

  def make_ciphers(kind)
    100.times do
      if kind == :finish_error
        # a block that is not complete
        cipher = MbedTLS::Cipher.new("AES-128-CBC")
        cipher.decrypt
        cipher.key = "1234567890123456"
        cipher.iv = "1234567890123456"
        cipher.update("short")
        begin
          cipher.finish
        rescue RuntimeError
        end
      else
        cipher = MbedTLS::Cipher.new("AES-256-GCM")
        cipher.encrypt
        unless kind == :none
          cipher.key = "12345678901234567890123456789012"
          cipher.iv = "1234567890ab"
        end
        if kind == :encrypt
          cipher.update_ad("a_a_d")
          cipher.update("Hello, World!")
          cipher.finish
          cipher.write_tag
        end
      end
    end
    nil
  end
end
