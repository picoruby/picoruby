class RegexpByteLoopTest < Picotest::Test
  def test_empty_match_steps_one_byte_on_binary
    return unless RUBY_ENGINE == "mruby"
    assert_equal "-\xC3-\xA9-".b, "\xC3\xA9".b.gsub(//, "-")
    assert_equal ["\xC3".b, "\xA9".b], "\xC3\xA9".b.split(//)
    assert_equal 3, "\xC3\xA9".b.scan(//).size
  end

  def test_empty_match_steps_one_character_on_utf8
    assert_equal "-é-", "é".gsub(//, "-")
    assert_equal ["é"], "é".split(//)
  end

  def test_split_and_start_with_on_binary
    return unless RUBY_ENGINE == "mruby"
    assert_equal ["a", "b", "c"], "a\xFFb\xFFc".b.split(n('\xFF'))
    assert_true "\xFFb".b.start_with?(n('\xFF'))
  end

  def test_block_forms_on_binary
    return unless RUBY_ENGINE == "mruby"
    assert_equal "X\xFE".b, "\xff\xfe".b.gsub(n('\xff')) { "X" }
    seen = []
    "\xC3\xA9".b.scan(n('.')) { |m| seen << m.bytesize }
    assert_equal [1, 1], seen
  end

  private

  def n(source)
    Regexp.new(source, "n")
  end
end
