# The expected values are CRuby's openssl (4.0.2 over OpenSSL 3.5)
class OpenSSLTest < Picotest::Test
  SHA256_ABC = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"

  def hex(bytes)
    Digest.hexencode(bytes)
  end

  def unhex(hex)
    out = ""
    i = 0
    while i < hex.size
      out << hex[i, 2].to_i(16).chr
      i += 2
    end
    out
  end

  def test_require_name
    assert_false require("openssl")
  end

  def test_error_classes
    assert_true OpenSSL::OpenSSLError.new.is_a?(StandardError)
    assert_true OpenSSL::Digest::DigestError.new.is_a?(OpenSSL::OpenSSLError)
    assert_true OpenSSL::Cipher::CipherError.new.is_a?(OpenSSL::OpenSSLError)
    assert_true OpenSSL::Cipher::AuthTagError.new.is_a?(OpenSSL::Cipher::CipherError)
    assert_true OpenSSL::KDF::KDFError.new.is_a?(OpenSSL::OpenSSLError)
  end

  def test_digest_class_methods
    assert_equal SHA256_ABC, OpenSSL::Digest::SHA256.hexdigest("abc")
    assert_equal SHA256_ABC, hex(OpenSSL::Digest.digest("SHA256", "abc"))
    assert_equal SHA256_ABC, OpenSSL::Digest.hexdigest("sha256", "abc")
    assert_equal "a9993e364706816aba3e25717850c26c9cd0d89d", OpenSSL::Digest.hexdigest("sha1", "abc")
    assert_equal "kAFQmDzST7DWlj99KOF/cg==", OpenSSL::Digest.base64digest("MD5", "abc")
    assert_equal "kAFQmDzST7DWlj99KOF/cg==", OpenSSL::Digest::MD5.base64digest("abc")
    assert_equal "cb00753f45a35e8bb5a03d699ac65007272c32ab0eded1631a8b605a43ff5bed8086072ba1e7cc2358baeca134c825a7",
                 OpenSSL::Digest::SHA384.hexdigest("abc")
    assert_equal "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f",
                 OpenSSL::Digest::SHA512.hexdigest("abc")
  end

  def test_digest_names
    assert_equal "SHA256", OpenSSL::Digest.new("sha256").name
    assert_equal "SHA256", OpenSSL::Digest.new("SHA-256").name
    assert_equal "SHA256", OpenSSL::Digest::SHA256.new.name
    assert_equal "SHA1", OpenSSL::Digest.new(OpenSSL::Digest::SHA1.new).name
    assert_equal "MD5", OpenSSL::Digest::MD5.new.name
    assert_raise(OpenSSL::Digest::DigestError, "unsupported digest algorithm: bogus") { OpenSSL::Digest.new("bogus") }
  end

  def test_digest_lengths
    assert_equal 32, OpenSSL::Digest::SHA256.new.digest_length
    assert_equal 64, OpenSSL::Digest::SHA256.new.block_length
    assert_equal 128, OpenSSL::Digest::SHA512.new.block_length
    assert_equal 16, OpenSSL::Digest::MD5.new.digest_length
    assert_equal 20, OpenSSL::Digest.new("SHA1").size
  end

  def test_digest_instances
    d = OpenSSL::Digest.new("SHA256", "abc")
    assert_equal SHA256_ABC, d.hexdigest
    assert_equal SHA256_ABC, d.to_s
    assert_equal 32, d.digest.bytesize
    d = OpenSSL::Digest::SHA256.new
    assert_equal d, d.update("a")
    d << "b"
    d.update("c")
    assert_equal SHA256_ABC, d.hexdigest
    # the input stays after a digest
    assert_equal SHA256_ABC, d.hexdigest
    assert_equal d, d.reset
    assert_equal OpenSSL::Digest::SHA256.hexdigest(""), d.hexdigest
  end

  def test_digest_copies_go_on_apart
    d = OpenSSL::Digest::SHA256.new("a")
    e = d.dup
    e << "b"
    assert_equal OpenSSL::Digest::SHA256.hexdigest("a"), d.hexdigest
    assert_equal OpenSSL::Digest::SHA256.hexdigest("ab"), e.hexdigest
    assert_true OpenSSL::Digest::SHA256.new("a") == OpenSSL::Digest::SHA256.new("a")
    assert_false OpenSSL::Digest::SHA256.new("a") == OpenSSL::Digest::SHA256.new("b")
  end

  def test_hmac_class_methods
    assert_equal "f7bc83f430538424b13298e6aa6fb143ef4d59a14946175997479dbc2d1a3cd8",
                 OpenSSL::HMAC.hexdigest("SHA256", "key", "The quick brown fox jumps over the lazy dog")
    assert_equal "104152c5bfdca07bc633eebd46199f0255c9f49d", OpenSSL::HMAC.hexdigest(OpenSSL::Digest.new("sha1"), "key", "data")
    assert_equal "UDH+PZicbRU3oBP6bnOdojRj/a7DtwE32Cjjas4iG9A=", OpenSSL::HMAC.base64digest("SHA256", "key", "data")
    assert_equal 32, OpenSSL::HMAC.digest("SHA256", "key", "data").bytesize
    assert_equal "e528c4d99e6177f5841f712a143b90843299a4aa181a06501422d9ca862bd2a5", OpenSSL::HMAC.hexdigest("SHA256", "", "data")
    assert_raise(OpenSSL::Digest::DigestError) { OpenSSL::HMAC.new("key", "bogus") }
  end

  # A key longer than the block is hashed first; the block is 64 bytes
  # for MD5, SHA1 and SHA256, 128 for SHA384 and SHA512
  def test_hmac_keys_longer_than_the_block
    assert_equal "38a034384b6cbf08275f34dc859e6d6b", OpenSSL::HMAC.hexdigest("MD5", "k" * 100, "data")
    assert_equal "554a9e59c27e8f4d56e3bd2c85ae2e97fdb583d3c5be8472899309e12daff416b19864d403bf0e72cf9b83ab0b35dd5bbe08dfe917cfaf44c486cb26f9cf3f73",
                 OpenSSL::HMAC.hexdigest("SHA512", "k" * 65, "data")
    assert_equal "a23f6de776df36fc508c00ffdb962b1b30642e5c7e56ca255a60e5ddaeefdab3565b361e002eac24508ff01f2fc8a16af43b1a2705a802688e3409d954f4d84c",
                 OpenSSL::HMAC.hexdigest("SHA512", "k" * 128, "data")
    assert_equal "e73cbcfebeafe0871bb26fabfa1478802164e8e06d0eed3064c9be9591fa338f8f4b40b4cf6d3816fd3ef912d5342762",
                 OpenSSL::HMAC.hexdigest("SHA384", "k" * 129, "data")
  end

  def test_hmac_instances
    mac = "5031fe3d989c6d1537a013fa6e739da23463fdaec3b70137d828e36ace221bd0"
    h = OpenSSL::HMAC.new("key", "SHA256")
    h << "da"
    assert_equal h, h.update("ta")
    assert_equal mac, h.hexdigest
    assert_equal mac, h.to_s
    assert_equal mac, h.inspect
    assert_equal 32, h.digest.bytesize
    # the data stays after a digest
    assert_equal mac, h.hexdigest
    h.reset
    h << "data"
    assert_equal mac, h.hexdigest
    g = OpenSSL::HMAC.new("key", "SHA256")
    g << "da"
    f = g.dup
    f << "ta"
    assert_equal mac, f.hexdigest
    assert_equal OpenSSL::HMAC.hexdigest("SHA256", "key", "da"), g.hexdigest
    assert_true OpenSSL::HMAC.new("key", "SHA256").update("data") == OpenSSL::HMAC.new("key", "SHA256").update("data")
    assert_false OpenSSL::HMAC.new("key", "SHA256").update("data") == OpenSSL::HMAC.new("key", "SHA256").update("datb")
    assert_false OpenSSL::HMAC.new("key", "SHA256").update("data") == OpenSSL::HMAC.new("key", "SHA1").update("data")
    assert_false OpenSSL::HMAC.new("key", "SHA256") == "x"
  end

  def test_pbkdf2
    assert_equal "0c60c80f961f0e71f3a9b524af6012062fe037a6", hex(OpenSSL::PKCS5.pbkdf2_hmac("password", "salt", 1, 20, "sha1"))
    assert_equal "ea6c014dc72d6f8ccd1ed92ace1d41f0d8de8957", hex(OpenSSL::PKCS5.pbkdf2_hmac_sha1("password", "salt", 2, 20))
    assert_equal "ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43",
                 hex(OpenSSL::PKCS5.pbkdf2_hmac("password", "salt", 2, 32, OpenSSL::Digest.new("SHA256")))
    # more than one block of output
    assert_equal "120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b4dbf3a2f3dad3377",
                 hex(OpenSSL::PKCS5.pbkdf2_hmac("password", "salt", 1, 40, "SHA256"))
    assert_equal "ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43",
                 hex(OpenSSL::KDF.pbkdf2_hmac("password", salt: "salt", iterations: 2, length: 32, hash: "sha256"))
    assert_equal "0c60c80f961f0e71f3a9b524af6012062fe037a6",
                 hex(OpenSSL::KDF.pbkdf2_hmac("password", salt: "salt", iterations: 1, length: 20, hash: OpenSSL::Digest.new("SHA1")))
    assert_equal "", OpenSSL::PKCS5.pbkdf2_hmac("password", "salt", 1, 0, "SHA1")
  end

  def test_pbkdf2_arguments
    assert_raise(OpenSSL::KDF::KDFError, "PKCS5_PBKDF2_HMAC: invalid iteration count") { OpenSSL::PKCS5.pbkdf2_hmac("password", "salt", 0, 20, "SHA1") }
    assert_raise(OpenSSL::KDF::KDFError) { OpenSSL::PKCS5.pbkdf2_hmac("password", "salt", -1, 20, "SHA1") }
    assert_raise(OpenSSL::KDF::KDFError) { OpenSSL::KDF.pbkdf2_hmac("password", salt: "salt", iterations: 0, length: 20, hash: "SHA1") }
    assert_raise(ArgumentError) { OpenSSL::PKCS5.pbkdf2_hmac("password", "salt", 1, -1, "SHA1") }
  end

  # RFC 6070 vectors, 4096 iterations: a loop this long inside a compiled
  # method leaked memory in picoruby-aot once (NoMemoryError here; #640)
  def test_pbkdf2_with_many_rounds
    assert_equal "4b007901b765489abead49d926f721d065a429c1", hex(OpenSSL::PKCS5.pbkdf2_hmac("password", "salt", 4096, 20, "SHA1"))
    assert_equal "c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a",
                 hex(OpenSSL::PKCS5.pbkdf2_hmac("password", "salt", 4096, 32, "SHA256"))
  end

  def test_secure_compare
    assert_true OpenSSL.fixed_length_secure_compare("abc", "abc")
    assert_false OpenSSL.fixed_length_secure_compare("abc", "abd")
    assert_raise(ArgumentError, "inputs must be of equal length") { OpenSSL.fixed_length_secure_compare("abc", "abcd") }
    assert_true OpenSSL.secure_compare("abc", "abc")
    assert_false OpenSSL.secure_compare("abc", "abd")
    assert_false OpenSSL.secure_compare("abc", "abcd")
  end

  def test_random_bytes
    assert_equal 5, OpenSSL::Random.random_bytes(5).bytesize
    assert_not_equal OpenSSL::Random.random_bytes(16), OpenSSL::Random.random_bytes(16)
  end

  def test_cipher_names
    names = OpenSSL::Cipher.ciphers
    %w[aes-128-cbc aes-192-cbc aes-256-cbc aes-128-gcm aes-192-gcm aes-256-gcm].each do |name|
      assert_true names.include?(name)
    end
    assert_equal "AES-256-GCM", OpenSSL::Cipher.new("aes-256-gcm").name
    assert_equal "AES-128-CBC", OpenSSL::Cipher.new("AES-128-CBC").name
    assert_raise(OpenSSL::Cipher::CipherError, "unsupported cipher algorithm: bogus") { OpenSSL::Cipher.new("bogus") }
  end

  def test_cipher_lengths
    gcm = OpenSSL::Cipher.new("aes-256-gcm")
    assert_equal 32, gcm.key_len
    assert_equal 12, gcm.iv_len
    assert_equal 1, gcm.block_size
    assert_true gcm.authenticated?
    cbc = OpenSSL::Cipher.new("aes-128-cbc")
    assert_equal 16, cbc.key_len
    assert_equal 16, cbc.iv_len
    assert_equal 16, cbc.block_size
    assert_false cbc.authenticated?
    assert_equal 24, OpenSSL::Cipher.new("aes-192-cbc").key_len
  end

  def test_gcm_encryption
    c = OpenSSL::Cipher.new("aes-256-gcm")
    assert_equal c, c.encrypt
    c.key = "k" * 32
    c.iv = "i" * 12
    c.auth_data = "ad"
    out = c.update("hello")
    out << c.final
    assert_equal "b2e194185d", hex(out)
    assert_equal "2cad697d478db0216e9a3c2dff880959", hex(c.auth_tag)
    assert_equal "2cad697d478db021", hex(c.auth_tag(8))
  end

  def test_gcm_decryption_takes_the_tag_and_the_data_in_either_order
    d = OpenSSL::Cipher.new("aes-256-gcm").decrypt
    d.key = "k" * 32
    d.iv = "i" * 12
    d.auth_tag = unhex("2cad697d478db0216e9a3c2dff880959")
    d.auth_data = "ad"
    assert_equal "hello", d.update(unhex("b2e194185d")) + d.final
    d = OpenSSL::Cipher.new("aes-256-gcm").decrypt
    d.key = "k" * 32
    d.iv = "i" * 12
    d.auth_data = "ad"
    d.auth_tag = unhex("2cad697d478db0216e9a3c2dff880959")
    assert_equal "hello", d.update(unhex("b2e194185d")) + d.final
  end

  def test_gcm_rejects_a_wrong_tag
    d = OpenSSL::Cipher.new("aes-256-gcm").decrypt
    d.key = "k" * 32
    d.iv = "i" * 12
    d.auth_data = "ad"
    d.auth_tag = "x" * 16
    d.update(unhex("b2e194185d"))
    assert_raise(OpenSSL::Cipher::AuthTagError, "AEAD authentication tag verification failed") { d.final }
    # with other additional data too
    d = OpenSSL::Cipher.new("aes-256-gcm").decrypt
    d.key = "k" * 32
    d.iv = "i" * 12
    d.auth_data = "other"
    d.auth_tag = unhex("2cad697d478db0216e9a3c2dff880959")
    d.update(unhex("b2e194185d"))
    assert_raise(OpenSSL::Cipher::AuthTagError) { d.final }
    # and without a tag
    d = OpenSSL::Cipher.new("aes-256-gcm").decrypt
    d.key = "k" * 32
    d.iv = "i" * 12
    d.update(unhex("b2e194185d"))
    assert_raise(OpenSSL::Cipher::AuthTagError) { d.final }
  end

  def test_gcm_with_no_input
    e = OpenSSL::Cipher.new("aes-128-gcm").encrypt
    e.key = "k" * 16
    e.iv = "i" * 12
    assert_equal "", e.update("")
    assert_equal "", e.final
    assert_equal "15e2cfd6b1ba86bbaf9b701c126f3f5a", hex(e.auth_tag)
  end

  def test_gcm_round_trip_with_random_key_and_iv
    e = OpenSSL::Cipher.new("aes-256-gcm").encrypt
    key = e.random_key
    iv = e.random_iv
    assert_equal 32, key.bytesize
    assert_equal 12, iv.bytesize
    e.auth_data = "header"
    text = "a message of some length, more than one block of sixteen bytes"
    ciphertext = e.update(text) + e.final
    assert_equal text.bytesize, ciphertext.bytesize
    d = OpenSSL::Cipher.new("aes-256-gcm").decrypt
    d.key = key
    d.iv = iv
    d.auth_tag = e.auth_tag
    d.auth_data = "header"
    assert_equal text, d.update(ciphertext) + d.final
  end

  def test_cbc_encryption
    c = OpenSSL::Cipher.new("aes-128-cbc").encrypt
    c.key = "k" * 16
    c.iv = "i" * 16
    assert_equal "0491faf24a0369be17245bb1dd70d0a3", hex(c.update("hello world!!") + c.final)
    # a whole block gets a block of padding
    c = OpenSSL::Cipher.new("aes-128-cbc").encrypt
    c.key = "k" * 16
    c.iv = "i" * 16
    assert_equal "03d4d02b6990b9e4397391e5e00acfa3a193f821c54fd4c97d19eba46b46a95e", hex(c.update("0123456789abcdef") + c.final)
    c = OpenSSL::Cipher.new("AES-256-CBC").encrypt
    c.key = "k" * 32
    c.iv = "i" * 16
    assert_equal "7810fffbaac2e7f9a61c2ab94bdd41a6", hex(c.update("abc") + c.final)
  end

  def test_cbc_decryption
    d = OpenSSL::Cipher.new("aes-128-cbc").decrypt
    d.key = "k" * 16
    d.iv = "i" * 16
    assert_equal "hello world!!", d.update(unhex("0491faf24a0369be17245bb1dd70d0a3")) + d.final
    d = OpenSSL::Cipher.new("aes-128-cbc").decrypt
    d.key = "x" * 16
    d.iv = "i" * 16
    d.update(unhex("0491faf24a0369be17245bb1dd70d0a3"))
    assert_raise(OpenSSL::Cipher::CipherError) { d.final }
  end

  # The IV is zeros until set, as in OpenSSL
  def test_cbc_without_an_iv
    c = OpenSSL::Cipher.new("aes-128-cbc").encrypt
    c.key = "k" * 16
    assert_equal "a965ec1db118d2934c4d7825b88c77f2", hex(c.update("abc") + c.final)
  end

  def test_cipher_goes_on_after_final
    c = OpenSSL::Cipher.new("aes-128-cbc").encrypt
    c.key = "k" * 16
    c.iv = "i" * 16
    a = c.update("abc") + c.final
    c.iv = "i" * 16
    b = c.update("abc") + c.final
    assert_equal a, b
    c.update("dropped")
    assert_equal c, c.reset
    assert_equal a, c.update("abc") + c.final
  end

  # As OpenSSL: the next final takes the last ciphertext block as its IV
  def test_cbc_goes_on_from_the_last_block
    c = OpenSSL::Cipher.new("aes-128-cbc").encrypt
    c.key = "k" * 16
    c.iv = "i" * 16
    a = c.update("abc") + c.final
    b = c.update("abc") + c.final
    m = c.update("0123456789abcdef") + c.final
    assert_equal "3af95fdd095462c5b21fa213d28a8d37", hex(a)
    assert_equal "f47a75dac3c82ddabd45ea70e0613734", hex(b)
    assert_equal "235893ece164276426f0b7cf787a4991b169d164947d384280967d7eccc2cd56", hex(m)
    d = OpenSSL::Cipher.new("aes-128-cbc").decrypt
    d.key = "k" * 16
    d.iv = "i" * 16
    assert_equal "abc", d.update(a) + d.final
    assert_equal "abc", d.update(b) + d.final
    assert_equal "0123456789abcdef", d.update(m) + d.final
  end

  # A GCM IV serves one message, as OpenSSL asks
  def test_gcm_needs_another_iv_after_final
    e = OpenSSL::Cipher.new("aes-128-gcm").encrypt
    e.key = "k" * 16
    e.iv = "i" * 12
    assert_equal "728a43", hex(e.update("one") + e.final)
    assert_raise(OpenSSL::Cipher::CipherError) { e.update("two") }
    assert_raise(OpenSSL::Cipher::CipherError) { e.final }
    e.reset
    assert_raise(OpenSSL::Cipher::CipherError) { e.update("two") }
    e.iv = "j" * 12
    assert_equal "11fd76", hex(e.update("two") + e.final)
    assert_equal "fb8b7a06091828396fb1907e7e2da2fa", hex(e.auth_tag)
    d = OpenSSL::Cipher.new("aes-128-gcm").decrypt
    d.key = "k" * 16
    d.iv = "j" * 12
    d.auth_tag = unhex("fb8b7a06091828396fb1907e7e2da2fa")
    assert_equal "two", d.update(unhex("11fd76")) + d.final
    assert_raise(OpenSSL::Cipher::CipherError) { d.update(unhex("11fd76")) }
    d.random_iv
    assert_equal "", d.update("x")
  end

  def test_gcm_tag_lengths
    d = OpenSSL::Cipher.new("aes-128-gcm").decrypt
    assert_raise(OpenSSL::Cipher::CipherError, "unable to set AEAD tag: invalid tag") { d.auth_tag = "" }
    assert_raise(OpenSSL::Cipher::CipherError, "unable to set AEAD tag: invalid tag") { d.auth_tag = "x" * 17 }
    d.key = "k" * 16
    # a truncated tag of 4 bytes or more is checked
    d.iv = "j" * 12
    d.auth_tag = unhex("fb8b7a06")
    assert_equal "two", d.update(unhex("11fd76")) + d.final
    # a tag of 1 to 3 bytes fails, right or wrong: Mbed TLS takes none
    d.iv = "j" * 12
    d.auth_tag = unhex("fb")
    d.update(unhex("11fd76"))
    assert_raise(OpenSSL::Cipher::AuthTagError) { d.final }
    d.auth_tag = unhex("00")
    d.update(unhex("11fd76"))
    assert_raise(OpenSSL::Cipher::AuthTagError) { d.final }
  end

  def test_cipher_arguments
    c = OpenSSL::Cipher.new("aes-256-gcm").encrypt
    assert_raise(ArgumentError, "key must be 32 bytes") { c.key = "short" }
    assert_raise(ArgumentError, "iv must be 12 bytes") { c.iv = "short" }
    assert_raise(OpenSSL::Cipher::CipherError, "key not set") { c.update("abc"); c.final }
    c.key = "k" * 32
    c.iv = "i" * 12
    assert_raise(OpenSSL::Cipher::CipherError, "retrieving the authentication tag failed") { c.auth_tag }
    cbc = OpenSSL::Cipher.new("aes-128-cbc").encrypt
    assert_raise(OpenSSL::Cipher::CipherError, "AEAD not supported by this cipher") { cbc.auth_data = "x" }
    assert_raise(OpenSSL::Cipher::CipherError, "AEAD not supported by this cipher") { cbc.auth_tag = "x" * 16 }
    assert_equal 1, (cbc.padding = 1)
    assert_raise(OpenSSL::Cipher::CipherError) { cbc.padding = 0 }
    assert_equal cbc, cbc.decrypt
  end

  # Bytes, as in CRuby: an index does not count UTF-8 characters
  def assert_binary(str)
    assert_equal(Encoding::BINARY, str.encoding)
    assert_equal(str.bytesize, str.size)
  end

  def test_binary_results
    assert_binary(OpenSSL::Digest::SHA256.digest("a"))
    assert_binary(OpenSSL::HMAC.digest("SHA256", "key", "a"))
    assert_binary(OpenSSL::PKCS5.pbkdf2_hmac("pass", "salt", 1, 48, "SHA256"))
    i = 0
    while i < 50
      assert_equal(12, OpenSSL::HMAC.digest("SHA256", "key", i.to_s)[0, 12].to_s.bytesize)
      i += 1
    end
  end

  def test_binary_cipher_results
    cipher = OpenSSL::Cipher.new("aes-256-gcm")
    cipher.encrypt
    cipher.key = "k" * 32
    cipher.iv = "i" * 12
    data = cipher.update("some text") + cipher.final
    assert_binary(data)
    assert_binary(cipher.auth_tag)
    # the plaintext too, which the caller may tag as UTF-8
    tag = cipher.auth_tag
    cipher = OpenSSL::Cipher.new("aes-256-gcm")
    cipher.decrypt
    cipher.key = "k" * 32
    cipher.iv = "i" * 12
    cipher.auth_tag = tag
    assert_binary(cipher.update(data) + cipher.final)
  end
end
