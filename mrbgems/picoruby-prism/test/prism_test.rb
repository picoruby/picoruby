# The expected values come from CRuby 4.0.10 with the prism gem 2.1.0.
#
# The test binary has no prism gem on the load path. These tests cover only
# the C part (Prism::LibRubyParser). The LoadError without the Ruby files is
# not tested: the test runner replaces Kernel#require with one that ignores
# a LoadError.
class PrismTest < Picotest::Test
  # The options that Prism.dump_options packs for no option: no filepath,
  # line 1, no encoding, eight flag bytes of 0 (version 0 is "latest"), and
  # no scopes
  OPTIONS = [0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0].pack("LlLCCCCCCCCL")

  def test_version
    assert_true Prism::VERSION.match?(/\A\d+\.\d+\.\d+\z/)
    assert_true Prism::VERSION.frozen?
  end

  # The header: "PRISM", the version, and the flag of semantic fields only
  def test_parse_header
    serialized = Prism::LibRubyParser.parse("1 + 2", OPTIONS)
    version = Prism::VERSION.split(".").map { |n| n.to_i }
    assert_equal "PRISM", serialized.byteslice(0, 5)
    assert_equal version, serialized.byteslice(5, 3).bytes
    assert_equal "ASCII-8BIT", serialized.encoding.to_s
  end

  def test_lex_is_binary
    assert_equal "ASCII-8BIT", Prism::LibRubyParser.lex("a = 1", OPTIONS).encoding.to_s
  end

  # The tokens come first, then the serialized tree with its header
  def test_parse_lex
    serialized = Prism::LibRubyParser.parse_lex("a = 1", OPTIONS)
    assert_true serialized.include?("PRISM")
    assert_equal "ASCII-8BIT", serialized.encoding.to_s
  end

  def test_parse_comments
    assert_equal "PRISM", Prism::LibRubyParser.parse_comments("# c", OPTIONS).byteslice(0, 5)
  end

  def test_parse_success
    assert_true Prism::LibRubyParser.parse_success?("1 + 2", OPTIONS)
    assert_false Prism::LibRubyParser.parse_success?("1 +", OPTIONS)
  end

  def test_parse_errors_format_no_error
    assert_equal [-1, ""], Prism::LibRubyParser.parse_errors_format("1 + 2", OPTIONS, 1)
  end

  # Level 0 is a syntax error. The text is the message of the SyntaxError
  # that CRuby raises for Prism.parse("1 +", raise_error: :plain).
  def test_parse_errors_format_syntax
    level, formatted = Prism::LibRubyParser.parse_errors_format("1 +", OPTIONS, 1)
    assert_equal 0, level
    assert_equal "UTF-8\0" +
      ":1: syntax errors found\n" +
      "> 1 | 1 +\n" +
      "    |    ^ unexpected end-of-input, assuming it is closing the parent top level context\n" +
      "    |    ^ unexpected end-of-input; expected an expression after the operator\n",
      formatted
  end
end
