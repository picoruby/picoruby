# The expected values come from CRuby 4.0.10.
class EncodingExtTest < Picotest::Test
  # IRB's form (irb/input-method.rb): the name of the encoding Reline needs
  def test_name
    assert_equal "UTF-8", Encoding::UTF_8.name
    assert_equal "ASCII-8BIT", Encoding::ASCII_8BIT.name
    assert_equal "US-ASCII", Encoding::US_ASCII.name
    assert_equal "String", Encoding::UTF_8.name.class.to_s
  end

  def test_name_of_string_encoding
    assert_equal "UTF-8", "a".encoding.name
    assert_equal "ASCII-8BIT", "a".b.encoding.name
    assert_equal "UTF-8", Encoding.find("utf-8").name
  end

  def test_aliases_share_the_value
    assert_true Encoding::BINARY.equal?(Encoding::ASCII_8BIT)
    assert_true Encoding::ASCII.equal?(Encoding::US_ASCII)
  end

  def test_force_encoding_takes_the_constant
    assert_equal "ASCII-8BIT", "a".force_encoding(Encoding::BINARY).encoding.name
    assert_equal "UTF-8", "a".b.force_encoding(Encoding::UTF_8).encoding.name
  end

  # Only the encodings have #name
  def test_string_has_no_name
    assert_false "UTF-8".respond_to?(:name)
  end

  # IRB's form (irb/locale.rb): a constant of a legacy locale
  def test_euc_jp
    map = { 'ujis' => Encoding::EUC_JP, 'euc' => Encoding::EUC_JP }
    assert_equal "EUC-JP", map['ujis'].name
  end

  def test_frozen
    assert_true Encoding::UTF_8.frozen?
    assert_true Encoding::EUC_JP.frozen?
  end
end
