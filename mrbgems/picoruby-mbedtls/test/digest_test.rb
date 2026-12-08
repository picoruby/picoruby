require 'base64'

class DigestTest < Picotest::Test
  def test_digest_sha256_update_finish
    digest = MbedTLS::Digest.new(:sha256)
    digest.update('Hello, World!')
    hex = digest.finish.bytes.map { |b| b.to_s(16).rjust(2, '0') }.join

    assert_equal('dffd6021bb2bd5b0af676290809ec3a53191dd81c7f70a4b28688a362182986f', hex)

    digest.free
  end

  def test_digest_sha1_update_finish
    digest = MbedTLS::Digest.new(:sha1)
    digest.update('Hello, World!')
    hex = digest.finish.bytes.map { |b| b.to_s(16).rjust(2, '0') }.join

    assert_equal('0a0a9f2a6772942557ab5355d76af442f8f65e01', hex)

    digest.free
  end

  def test_digest_sha1_websocket_key
    # Test SHA-1 for WebSocket handshake
    # Example from RFC 6455
    key = "dGhlIHNhbXBsZSBub25jZQ=="
    guid = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"

    digest = MbedTLS::Digest.new(:sha1)
    digest.update(key + guid)
    result = digest.finish

    # Expected Accept key: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=
    expected = Base64.decode64("s3pPLMBiTxaQ9kYGzzhZRbK+xOo=")
    assert_equal(expected, result)

    digest.free
  end

  def hex_of(algorithm, input)
    digest = MbedTLS::Digest.new(algorithm)
    digest.update(input)
    digest.finish.bytes.map { |b| b.to_s(16).rjust(2, '0') }.join
  end

  # the expected values are CRuby's Digest
  def test_digest_md5_sha384_sha512
    assert_equal('65a8e27d8879283831b664bd8b7f0ad4', hex_of(:md5, 'Hello, World!'))
    assert_equal('5485cc9b3365b4305dfb4e8337e0a598a574f8242bf17289e0dd6c20a3cd44a089de16ab4ab308f63e44b1170eb5f515', hex_of(:sha384, 'Hello, World!'))
    assert_equal('374d794a95cdcfd8b35993185fef9ba368f160d8daf432d08ba9f1ed1e5abe6cc69291e0fa2fe0006a52570ef18c19def4e617c33ce52ef0a6e5fbe318cb0387', hex_of(:sha512, 'Hello, World!'))
  end

  def test_digest_dup_goes_on_independently
    digest = MbedTLS::Digest.new(:sha256)
    digest.update('Hello, ')
    # the copy ends at "Hello, "; the original takes more input after that
    copy = digest.dup
    assert_equal('23429bd9ba98dd5140309bb9b0094b3aad642430fff6fb3ca61f008ce644f34a',
                 copy.finish.bytes.map { |b| b.to_s(16).rjust(2, '0') }.join)
    digest.update('World!')
    assert_equal('dffd6021bb2bd5b0af676290809ec3a53191dd81c7f70a4b28688a362182986f',
                 digest.finish.bytes.map { |b| b.to_s(16).rjust(2, '0') }.join)
  end

  # 100 objects each. One that is not released costs more than 30 bytes,
  # and its context more than 100.
  def test_digest_releases_memory
    skip "the context is in the heap of the VM on FemtoRuby only" unless RUBY_ENGINE == 'mruby/c'
    assert_in_delta(0, heap_growth(:none), 1000)
    assert_in_delta(0, heap_growth(:finish), 1000)
    assert_in_delta(0, heap_growth(:error), 1000)
  end

  # The growth of the used size over 100 objects, after a first round
  def heap_growth(kind)
    require 'picorubyvm'
    make_digests(kind)
    before = PicoRubyVM.memory_statistics[:used]
    make_digests(kind)
    PicoRubyVM.memory_statistics[:used] - before
  end

  def make_digests(kind)
    100.times do
      if kind == :error
        begin
          MbedTLS::Digest.new(:none)
        rescue RuntimeError
        end
      else
        digest = MbedTLS::Digest.new(:sha256)
        digest.update('Hello, World!')
        digest.finish if kind == :finish
      end
    end
    nil
  end
end
