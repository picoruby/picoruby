class YAMLMultilineScalarTest < Picotest::Test
  def setup
    require "yaml"
  end

  def test_plain
    assert_equal({"a" => "foo bar baz", "b" => 1}, YAML.load("a: foo\n  bar\n    baz\nb: 1\n"))
    assert_equal({"a" => "foo\nbar"}, YAML.load("a: foo\n\n  bar\n"))
    assert_equal({"a" => "foo\n\nbar"}, YAML.load("a: foo\n\n  \n  bar\n"))
    assert_equal({"a" => "foo bar", "b" => 1}, YAML.load("a: foo\r\n  bar\r\nb: 1\r\n"))
    # on the line below its key
    assert_equal({"a" => "foo bar"}, YAML.load("a:\n  foo\n  bar\n"))
    # as the document
    assert_equal("foo bar baz", YAML.load("foo\nbar\n baz\n---\nx\n"))
    assert_equal("foo bar", YAML.load("--- foo\nbar\n...\n"))
  end

  def test_plain_takes_what_is_a_value_of_its_own_on_one_line
    assert_equal({"a" => "1 2"}, YAML.load("a: 1\n  2\n"))
    assert_equal({"a" => "true ~"}, YAML.load("a: true\n  ~\n"))
    assert_equal({"a" => "1\n2"}, YAML.load("a: 1\n\n  2\n"))
    assert_equal({"a" => ":foo\nbar"}, YAML.load("a: :foo\n\n  bar\n"))
    assert_equal({"a" => "foo - bar [x] \"y\""}, YAML.load("a: foo\n  - bar\n  [x]\n  \"y\"\n"))
  end

  def test_plain_ends
    assert_equal({"a" => "foo bar", "b" => 1}, YAML.load("a: foo\n  bar # c\nb: 1\n"))
    assert_equal({"a" => "foo", "b" => 1}, YAML.load("a: foo\n\n  \nb: 1\n"))
    assert_equal({"a" => "foo", "b" => 1}, YAML.load("a: foo\n  # c\nb: 1\n"))
    assert_equal({"a" => 1, "b" => [2]}, YAML.load("a: 1\nb:\n- 2\n"))
  end

  def test_in_lists
    assert_equal(["foo bar", "baz"], YAML.load("- foo\n  bar\n- baz\n"))
    assert_equal(["foo bar", 1], YAML.load("- \"foo\n  bar\"\n- 1\n"))
    assert_equal([["foo bar", "x"]], YAML.load("- - foo\n    bar\n  - x\n"))
    assert_equal([{"a" => "foo bar", "b" => 2}], YAML.load("- a: foo\n    bar\n  b: 2\n"))
    assert_equal([{"a" => "foo bar", "b" => 2}], YAML.load("- a: 'foo\n    bar'\n  b: 2\n"))
  end

  def test_quoted
    assert_equal({"a" => "foo bar", "b" => 1}, YAML.load("a: \"foo  \n   bar\" # c\nb: 1\n"))
    assert_equal({"a" => "foo\nbar"}, YAML.load("a: \"foo\n\n  bar\"\n"))
    assert_equal({"a" => " foo "}, YAML.load("a: \"\n  foo\n  \"\n"))
    assert_equal({"a" => "it's ok"}, YAML.load("a: 'it''s\n  ok'\n"))
    assert_equal({"a" => "foo bar"}, YAML.load("a:\n  'foo\n  bar'\n"))
    assert_equal("foo bar", YAML.load("\"foo\nbar\"\n"))
  end

  def test_quoted_takes_what_ends_a_plain_scalar
    assert_equal({"a" => "x: y # z b: 1 - w"}, YAML.load("a: \"x: y\n  # z\n  b: 1\n- w\"\n"))
    assert_equal({"a" => "x: y # z b: 1"}, YAML.load("a: 'x: y\n  # z\n  b: 1'\n"))
  end

  # No YAML: read line by line
  def test_quoted_that_nothing_closes
    assert_equal({"a" => "\"foo", "b" => 1}, YAML.load("a: \"foo\nb: 1\n"))
    assert_equal({"a" => "\"foo", "b" => "ok"}, YAML.load("a: \"foo\nb: \"ok\"\n"))
    assert_equal({"a" => "'foo", "b" => "ok"}, YAML.load("a: 'foo\nb: 'ok'\n"))
  end

  def test_escaped_line_break
    assert_equal({"a" => "foobar"}, YAML.load("a: \"foo\\\n  bar\"\n"))
    assert_equal({"a" => "foo  bar"}, YAML.load("a: \"foo \\\n  \\ bar\"\n"))
    assert_equal({"a" => "foo\nbar"}, YAML.load("a: \"foo\\\n\n  bar\"\n"))
    assert_equal({"a" => "abc"}, YAML.load("a: \"a\\\n  b\\\n  c\"\n"))
    assert_equal({"a" => "foo\\ bar"}, YAML.load("a: \"foo\\\\\n  bar\"\n"))
    assert_equal({"a" => "foo\n bar"}, YAML.load("a: \"foo\\n\n  bar\"\n"))
    assert_equal({"a" => "x foo  bar"}, YAML.load("a: \"x\n  foo\\ \n  bar\"\n"))
    assert_equal({"a" => "foo\\ bar"}, YAML.load("a: 'foo\\\n  bar'\n"))
  end

  def test_escaped_space_at_the_end_of_a_line
    assert_equal({"a" => "foo  bar"}, YAML.load("a: \"foo\\ \n  bar\"\n"))
    assert_equal({"a" => "foo\t bar"}, YAML.load("a: \"foo\\\t\n  bar\"\n"))
    assert_equal({"a" => "x foo\t bar"}, YAML.load("a: \"x\n  foo\\\t\n  bar\"\n"))
    assert_equal(["foo  bar"], YAML.load("- &x \"foo\\  \n  bar\"\n"))
    assert_equal("foo  bar", YAML.load("\"foo\\ \nbar\"\n"))
    assert_equal([["foo  bar"]], YAML.load("- - \"foo\\ \n    bar\"\n"))
    assert_equal([[["foo\t bar"]]], YAML.load("- - - \"foo\\\t\n      bar\"\n"))
    assert_equal({"a" => "foobar"}, YAML.load("a: \"foo\\\r\n  bar\"\r\n"))
  end

  def test_anchors
    yaml = "a: &x foo\n  bar\nb: *x\nc: &y \"foo\n\n  baz\"\nd: *y\n"
    expected = {"a" => "foo bar", "b" => "foo bar", "c" => "foo\nbaz", "d" => "foo\nbaz"}
    assert_equal(expected, YAML.load(yaml, aliases: true))
  end

  def test_binary
    assert_equal({"a" => "Hello, World"}, YAML.load("a: !binary SGVsbG8s\n  IFdvcmxk\n"))
  end

  # what YAML.dump of CRuby writes
  def test_long_strings_of_psych
    yaml = <<~'YAML'
      ---
      a: The quick brown fox jumps over the lazy dog, and then it does so once again for
        good measure
      b: "- The quick brown fox: jumps over the lazy dog, and then it does so once again
        for good\tmeasure"
    YAML
    text = "The quick brown fox jumps over the lazy dog, and then it does so once again for good measure"
    tab = "- The quick brown fox: jumps over the lazy dog, and then it does so once again for good\tmeasure"
    assert_equal({"a" => text, "b" => tab}, YAML.load(yaml))
  end
end
