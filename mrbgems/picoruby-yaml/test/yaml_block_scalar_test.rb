# Block scalars (| and >) and the !binary tag. Every expected value here is
# what CRuby's Psych loads from the same document.
class YAMLBlockScalarTest < Picotest::Test
  def test_literal
    assert_equal({"a" => "x\ny\n", "b" => 1}, YAML.load("a: |\n  x\n  y\nb: 1\n"))
    assert_equal({"a" => {"b" => "x\n", "c" => 2}}, YAML.load("a:\n  b: |\n    x\n  c: 2\n"))
  end

  def test_literal_keeps_what_is_yaml_elsewhere
    yaml = "a: |\n  k: v\n  - i\n  # no comment\n    deeper\n\n  'q' *x\nb: 1\n"
    assert_equal({"a" => "k: v\n- i\n# no comment\n  deeper\n\n'q' *x\n", "b" => 1}, YAML.load(yaml))
  end

  def test_chomping
    assert_equal({"a" => "x", "b" => 1}, YAML.load("a: |-\n  x\n\n\nb: 1\n"))
    assert_equal({"a" => "x\n", "b" => 1}, YAML.load("a: |\n  x\n\n\nb: 1\n"))
    assert_equal({"a" => "x\n\n\n", "b" => 1}, YAML.load("a: |+\n  x\n\n\nb: 1\n"))
  end

  def test_chomping_at_the_end_of_the_document
    assert_equal({"a" => "x\n"}, YAML.load("a: |\n  x\n\n"))
    assert_equal({"a" => "x\n\n\n"}, YAML.load("a: |+\n  x\n\n\n"))
    # no line break ends the last line
    assert_equal({"a" => "x"}, YAML.load("a: |\n  x"))
    assert_equal({"a" => "x"}, YAML.load("a: |+\n  x"))
    assert_equal({"a" => "x\n"}, YAML.load("a: |+\n  x\n  "))
  end

  def test_folded
    assert_equal({"a" => "x y\nz\n", "b" => 1}, YAML.load("a: >\n  x\n  y\n\n  z\nb: 1\n"))
    assert_equal({"a" => "x y"}, YAML.load("a: >-\n  x\n  y\n"))
    # the breaks around a deeper line stay
    assert_equal({"a" => "\nx\n  y\nz\n"}, YAML.load("a: >\n\n  x\n    y\n  z\n\n"))
  end

  def test_indentation_indicator
    assert_equal({"a" => "  x\ny\n"}, YAML.load("a: |2\n    x\n  y\n"))
    assert_equal({"a" => " x"}, YAML.load("a: |1-\n  x\n"))
    assert_equal({"a" => " x"}, YAML.load("a: |-1\n  x\n"))
  end

  def test_a_line_of_spaces
    assert_equal({"a" => "x\n   \ny\n"}, YAML.load("a: |\n  x\n     \n  y\n"))
    assert_equal({"a" => "x\n\ny\n"}, YAML.load("a: |\n  x\n \n  y\n"))
  end

  def test_empty_block
    assert_equal({"a" => "", "b" => 1}, YAML.load("a: |\nb: 1\n"))
    assert_equal({"a" => "\n\n", "b" => 1}, YAML.load("a: |+\n\n\nb: 1\n"))
  end

  def test_crlf
    assert_equal({"a" => "x\ny\n", "b" => 1}, YAML.load("a: |\r\n  x\r\n  y\r\nb: 1\r\n"))
  end

  def test_in_a_list
    assert_equal(["x: 1\n- y\n", 2], YAML.load("- |\n  x: 1\n  - y\n- 2\n"))
    assert_equal([{"k" => "x\n", "j" => 1}, 2], YAML.load("- k: |\n    x\n  j: 1\n- 2\n"))
    assert_equal(["x\n"], YAML.load("- | # a note: here\n  x\n"))
  end

  def test_comment_and_anchor_on_the_header
    assert_equal({"a" => "x\n"}, YAML.load("a: | # note\n  x\n"))
    assert_equal({"a" => "x\n", "b" => "y"}, YAML.load("a: |\t# note\n  x\nb: y\t# note\n"))
    assert_equal({"a" => "x\n", "b" => "x\n"}, YAML.load("a: &t |\n  x\nb: *t\n", aliases: true))
  end

  def test_multibyte_text
    assert_equal({"a" => "\u3042\n\u3044\n"}, YAML.load("a: |\n  \u3042\n  \u3044\n"))
  end

  def test_not_a_header
    assert_equal({"a" => "x | y", "b" => "x > y"}, YAML.load("a: x | y\nb: x > y\n"))
    assert_equal({"a" => "|", "b" => ">-"}, YAML.load("a: \"|\"\nb: '>-'\n"))
  end

  def test_binary
    assert_equal({"a" => "hello", "b" => 1}, YAML.load("a: !binary |-\n  aGVs\n  bG8=\nb: 1\n"))
    assert_equal({"a" => "hello"}, YAML.load("a: !!binary |\n  aGVsbG8=\n"))
    assert_equal({"a" => "hello", "b" => "hello"}, YAML.load("a: !binary aGVsbG8= # note\nb: !!binary \"aGVsbG8=\"\n"))
    assert_equal(["hello", 2], YAML.load("- !binary |\n  aGVsbG8=\n- 2\n"))
    # a comment that looks like a mapping
    assert_equal(["hello", "x", {"k" => "v"}], YAML.load("- !binary aGVsbG8= # a: b\n- x # a: b\n- k: v # a: b\n"))
    # no Base64, but a comment
    assert_equal({"a" => "", "b" => ""}, YAML.load("a: !binary # aGk=\nb: !!binary\n"))
    # Base64 that reads as an integer elsewhere
    v = YAML.load("a: !binary 1234\n")["a"]
    assert_equal([215, 109, 248], [v.getbyte(0), v.getbyte(1), v.getbyte(2)])
  end

  def test_binary_with_an_anchor
    yaml = "a: &t !binary |\n  aGk=\nb: *t\nc: !binary &u aGk=\nd: *u\n"
    assert_equal({"a" => "hi", "b" => "hi", "c" => "hi", "d" => "hi"}, YAML.load(yaml, aliases: true))
  end

  def test_binary_is_not_text
    v = YAML.load("a: !binary |\n  /9g=\n")["a"]
    assert_equal(2, v.bytesize)
    assert_equal(255, v.getbyte(0))
    # mruby/c has no encodings
    assert_equal(2, v.size)
  end
end
