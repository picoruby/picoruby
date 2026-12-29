class HmacTest < Picotest::Test
  def test_hmac_update_digest
    hmac = MbedTLS::HMAC.new('thisisasecretkey', 'sha256')
    hmac.update('Hello, World!')
    hex = hmac.digest.bytes.map { |b| b.to_s(16).rjust(2, '0') }.join
    assert_equal('4ad891fdfc32ebe14c466c138de6d9ea96129a11a139401f81ef9c0165c43608', hex)
  end

  def test_hmac_update_hex_digest
    hmac = MbedTLS::HMAC.new('thisisasecretkey', 'sha256')
    hmac.update('Hello, World!')
    assert_equal('4ad891fdfc32ebe14c466c138de6d9ea96129a11a139401f81ef9c0165c43608', hmac.hexdigest)
  end

  def test_hmac_with_an_unsupported_algorithm_raises
    assert_raise(ArgumentError) { MbedTLS::HMAC.new('thisisasecretkey', 'md5') }
    GC.start if Object.const_defined?(:GC)
  end

  # digest frees the context on FemtoRuby. The object itself stays valid.
  def test_hmac_after_digest_raises
    skip "digest keeps the context on PicoRuby" unless femtoruby?
    hmac = MbedTLS::HMAC.new('thisisasecretkey', 'sha256')
    hmac.update('Hello, World!')
    assert_equal(32, hmac.digest.bytesize)
    assert_raise(RuntimeError) { hmac.digest }
    assert_raise(RuntimeError) { hmac.update('x') }
  end

  # 100 objects each. One that is not released costs more than 30 bytes,
  # and its context more than 200.
  def test_hmac_without_digest_releases_memory
    skip "the context is in the heap of the VM on FemtoRuby only" unless femtoruby?
    assert_in_delta(0, heap_growth(:none), 1000)
  end

  def test_hmac_digest_releases_memory
    skip "the context is in the heap of the VM on FemtoRuby only" unless femtoruby?
    assert_in_delta(0, heap_growth(:digest), 1000)
    assert_in_delta(0, heap_growth(:hexdigest), 1000)
  end

  def test_hmac_init_failure_releases_memory
    skip "the context is in the heap of the VM on FemtoRuby only" unless femtoruby?
    assert_in_delta(0, heap_growth(:error), 1000)
  end

  # The growth of the used size over 100 objects, after a first round
  def heap_growth(kind)
    require 'picorubyvm'
    make_hmacs(kind)
    before = PicoRubyVM.memory_statistics[:used]
    make_hmacs(kind)
    PicoRubyVM.memory_statistics[:used] - before
  end

  def make_hmacs(kind)
    100.times do
      if kind == :error
        begin
          MbedTLS::HMAC.new('thisisasecretkey', 'md5')
        rescue ArgumentError
        end
      else
        hmac = MbedTLS::HMAC.new('thisisasecretkey', 'sha256')
        hmac.update('Hello, World!')
        hmac.digest if kind == :digest
        hmac.hexdigest if kind == :hexdigest
      end
    end
    nil
  end

  # the copy has the key and the input so far, and goes on by itself
  # (issue #614); the values come from OpenSSL::HMAC of CRuby
  def test_hmac_dup_goes_on_independently
    hmac = MbedTLS::HMAC.new('thisisasecretkey', 'sha256')
    hmac.update('Hello, ')
    copy = hmac.dup
    assert_equal('6097b300c94770c9d611924bfe6e64ab56efeefea4eabe85ee3753958bfb0427', copy.hexdigest)
    hmac.update('World!')
    assert_equal('4ad891fdfc32ebe14c466c138de6d9ea96129a11a139401f81ef9c0165c43608', hmac.hexdigest)
  end
end
