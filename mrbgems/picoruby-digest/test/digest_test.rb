# The expected values are CRuby's Digest
class DigestTest < Picotest::Test
  HELLO = "Hello, World!"
  SHA256_HELLO = "dffd6021bb2bd5b0af676290809ec3a53191dd81c7f70a4b28688a362182986f"

  def test_require_names
    assert_false require("digest")
    assert_false require("digest/md5")
    assert_false require("digest/sha1")
    assert_false require("digest/sha2")
  end

  def test_class_hexdigest_of_each_algorithm
    assert_equal("65a8e27d8879283831b664bd8b7f0ad4", Digest::MD5.hexdigest(HELLO))
    assert_equal("0a0a9f2a6772942557ab5355d76af442f8f65e01", Digest::SHA1.hexdigest(HELLO))
    assert_equal(SHA256_HELLO, Digest::SHA256.hexdigest(HELLO))
    assert_equal("5485cc9b3365b4305dfb4e8337e0a598a574f8242bf17289e0dd6c20a3cd44a089de16ab4ab308f63e44b1170eb5f515",
                 Digest::SHA384.hexdigest(HELLO))
    assert_equal("374d794a95cdcfd8b35993185fef9ba368f160d8daf432d08ba9f1ed1e5abe6cc69291e0fa2fe0006a52570ef18c19def4e617c33ce52ef0a6e5fbe318cb0387",
                 Digest::SHA512.hexdigest(HELLO))
  end

  def test_class_digest_and_base64digest
    assert_equal(32, Digest::SHA256.digest(HELLO).bytesize)
    assert_equal(SHA256_HELLO, Digest.hexencode(Digest::SHA256.digest(HELLO)))
    assert_equal("3/1gIbsr1bCvZ2KQgJ7DpTGR3YHH9wpLKGiKNiGCmG8=", Digest::SHA256.base64digest(HELLO))
  end

  def test_digest_keeps_the_input_going
    d = Digest::SHA256.new
    d << "Hello, "
    assert_equal("23429bd9ba98dd5140309bb9b0094b3aad642430fff6fb3ca61f008ce644f34a", d.hexdigest)
    d.update("World!")
    assert_equal(SHA256_HELLO, d.hexdigest)
    assert_equal(SHA256_HELLO, d.to_s)
  end

  def test_digest_bang_and_reset_start_over
    d = Digest::SHA256.new
    d << HELLO
    assert_equal(SHA256_HELLO, d.hexdigest!)
    assert_equal(Digest::SHA256.hexdigest(""), d.hexdigest)
    d << "x"
    d.reset
    assert_equal(Digest::SHA256.hexdigest(""), d.hexdigest)
  end

  def test_digest_with_a_string_leaves_no_input
    d = Digest::SHA256.new
    d << "something"
    assert_equal(SHA256_HELLO, d.hexdigest(HELLO))
    assert_equal(Digest::SHA256.hexdigest(""), d.hexdigest)
  end

  def test_equality
    d = Digest::SHA256.new
    d << HELLO
    assert_true(d == SHA256_HELLO)
    e = Digest::SHA256.new
    e << HELLO
    assert_true(d == e)
    assert_false(d == Digest::SHA256.new)
    assert_false(d == 1)
  end

  def test_lengths_and_inspect
    assert_equal(16, Digest::MD5.new.digest_length)
    assert_equal(32, Digest::SHA256.new.size)
    assert_equal(64, Digest::SHA1.new.block_length)
    assert_equal(128, Digest::SHA512.new.block_length)
    assert_equal("#<Digest::SHA256: e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855>",
                 Digest::SHA256.new.inspect)
  end

  def test_sha2_by_bit_length
    assert_equal(SHA256_HELLO, Digest::SHA2.new.hexdigest(HELLO))
    assert_equal(Digest::SHA384.hexdigest(HELLO), Digest::SHA2.new(384).hexdigest(HELLO))
    assert_equal(Digest::SHA512.hexdigest(HELLO), Digest::SHA2.new(512).hexdigest(HELLO))
    assert_equal(48, Digest::SHA2.new(384).digest_length)
    assert_true(Digest::SHA2.new(384).inspect.start_with?("#<Digest::SHA2:384 38b060a751a"))
    assert_raise(ArgumentError) { Digest::SHA2.new(224) }
  end

  def test_dup_goes_on_by_itself
    d = Digest::SHA256.new
    d << "Hello, "
    e = d.dup
    e << "World!"
    assert_equal("23429bd9ba98dd5140309bb9b0094b3aad642430fff6fb3ca61f008ce644f34a", d.hexdigest)
    assert_equal(SHA256_HELLO, e.hexdigest)
    c = e.clone
    c.reset
    assert_equal(SHA256_HELLO, e.hexdigest)
  end

  def test_class_and_instance
    assert_true(Digest::Base.ancestors.include?(Digest::Class))
    assert_true(Digest::Class.ancestors.include?(Digest::Instance))
    assert_true(Digest::SHA256.new.is_a?(Digest::Instance))
  end

  # A digest of its own, as OpenSSL::Digest is in CRuby: Digest::Class
  # gives the rest over update, finish and reset
  class Sum8 < Digest::Class
    def initialize
      @sum = 0
    end

    def update(str)
      bytes = str.bytes
      i = 0
      while i < bytes.size
        @sum = (@sum + bytes[i]) & 255
        i += 1
      end
      self
    end

    def reset
      @sum = 0
      self
    end

    private def finish
      @sum.chr
    end
  end

  def test_a_subclass_of_class_over_update_finish_and_reset
    assert_equal("01", Sum8.hexdigest("\x01"))
    d = Sum8.new
    d << "\x01"
    assert_equal("01", d.hexdigest)
    d << "\x02"
    assert_equal("03", d.hexdigest)
    assert_equal("03", d.hexdigest!)
    assert_equal("00", d.hexdigest)
    assert_equal("05", d.hexdigest("\x05"))
    assert_equal("00", d.hexdigest)
    assert_equal(1, d.digest_length)
    assert_raise(RuntimeError) { d.block_length }
    assert_true(Sum8.new.update("\x03") == "03")
  end

  def test_file
    skip("no File in this binary") unless Object.const_defined?(:File)
    if Object.const_defined?(:VFS)
      skip("no Littlefs in this binary") unless Object.const_defined?(:Littlefs)
      unless VFS::VOLUMES.any? { |v| v[:mountpoint] == "/" }
        fs = Littlefs.new(:flash, label: "DIGESTTEST")
        fs.mkfs
        VFS.mount(fs, "/")
      end
      path = "/picoruby_digest_test.txt"
    else
      path = "#{ENV['TMPDIR'] || '/tmp'}/picoruby_digest_test.txt"
    end
    f = File.open(path, "w")
    f.write(HELLO)
    f.close
    assert_equal(SHA256_HELLO, Digest::SHA256.file(path).hexdigest)
    d = Digest::SHA256.new
    assert_true(d.file(path).equal?(d))
    assert_equal(SHA256_HELLO, d.hexdigest)
    assert_equal(Digest::SHA2.new(512).hexdigest(HELLO), Digest::SHA2.file(path, 512).hexdigest)
    File.unlink(path)
  end

  def test_hexencode
    assert_equal("00ff", Digest.hexencode("\x00\xff"))
  end
end
