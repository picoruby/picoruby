class CmacTest < Picotest::Test
  def test_cmac_update_digest
    cmac = MbedTLS::CMAC.new('thisisasecretkey', 'aes')
    cmac.update('Hello, World!')
    hex = cmac.digest.bytes.map { |b| b.to_s(16).rjust(2, '0') }.join
    assert_equal('65c9b08b7919565f15a57c13e5fddce6', hex)
  end

  # update in parts gives the value of one update; each call returns the
  # receiver
  def test_cmac_update_in_parts
    cmac = MbedTLS::CMAC.new('thisisasecretkey', 'aes')
    assert_equal(cmac, cmac.update('Hello, '))
    assert_equal(cmac, cmac.update('World!'))
    hex = cmac.digest.bytes.map { |b| b.to_s(16).rjust(2, '0') }.join
    assert_equal('65c9b08b7919565f15a57c13e5fddce6', hex)
  end

  def test_cmac_reset
    cmac = MbedTLS::CMAC.new('thisisasecretkey', 'aes')
    cmac.update('garbage')
    assert_equal(cmac, cmac.reset)
    cmac.update('Hello, World!')
    hex = cmac.digest.bytes.map { |b| b.to_s(16).rjust(2, '0') }.join
    assert_equal('65c9b08b7919565f15a57c13e5fddce6', hex)
  end

  # mbedtls has no clone of a cipher context: no copy (issue #614)
  def test_cmac_cannot_be_copied
    cmac = MbedTLS::CMAC.new('thisisasecretkey', 'aes')
    cmac.update('Hello, ')
    assert_raise(TypeError) { cmac.dup }
    assert_raise(TypeError) { cmac.clone } if cmac.respond_to?(:clone)
    cmac.update('World!')
    hex = cmac.digest.bytes.map { |b| b.to_s(16).rjust(2, '0') }.join
    assert_equal('65c9b08b7919565f15a57c13e5fddce6', hex)
  end

  # 100 objects each. One that is not released costs more than 30 bytes,
  # and its context more than 200.
  def test_cmac_releases_memory
    skip "the context is in the heap of the VM on FemtoRuby only" unless RUBY_ENGINE == 'mruby/c'
    assert_in_delta(0, heap_growth(:none), 1000)
    assert_in_delta(0, heap_growth(:digest), 1000)
    assert_in_delta(0, heap_growth(:error), 1000)
  end

  # The growth of the used size over 100 objects, after a first round
  def heap_growth(kind)
    require 'picorubyvm'
    make_cmacs(kind)
    before = PicoRubyVM.memory_statistics[:used]
    make_cmacs(kind)
    PicoRubyVM.memory_statistics[:used] - before
  end

  def make_cmacs(kind)
    100.times do
      if kind == :error
        begin
          MbedTLS::CMAC._init_aes('short')
        rescue RuntimeError
        end
      else
        cmac = MbedTLS::CMAC.new('thisisasecretkey', 'aes')
        cmac.update('Hello, World!')
        cmac.digest if kind == :digest
      end
    end
    nil
  end
end
