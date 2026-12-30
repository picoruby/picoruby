# The start of a document (---, directives), a document that is no mapping,
# a list at the column of its key, and a value on the line below its key. Every expected value here is what
# CRuby's Psych loads from the same document.
class YAMLDocumentTest < Picotest::Test
  def test_document_start
    assert_equal({"a" => 1, "b" => {"c" => 2}}, YAML.load("---\na: 1\nb:\n  c: 2\n"))
    assert_equal(["a", "b"], YAML.load("---\n- a\n- b\n"))
    assert_equal({"a" => 1}, YAML.load("--- # note\na: 1\n"))
    assert_equal({"a" => 1}, YAML.load("# note\n\n---\n\na: 1\n"))
    assert_equal({"a" => 1}, YAML.load("%YAML 1.1\n---\na: 1\n"))
  end

  def test_load_reads_the_first_document
    assert_equal({"a" => 1}, YAML.load("---\na: 1\n---\nb: 2\n"))
    assert_equal({"a" => 1}, YAML.load("a: 1\n---\nb: 2\n"))
    assert_equal({"a" => 1}, YAML.load("a: 1\n...\n"))
    assert_equal({"a" => "x\n"}, YAML.load("a: |\n  x\n---\nb: 2\n"))
  end

  def test_node_on_the_line_of_the_start
    assert_equal({}, YAML.load("--- {}\n"))
    assert_equal([], YAML.load("--- []\n"))
    assert_equal([1, 2], YAML.load("--- [1, 2]\n"))
    assert_equal("text", YAML.load("--- text\n...\n"))
    assert_equal("a: b", YAML.load("--- \"a: b\"\n"))
    assert_equal("x\ny\n", YAML.load("--- |\n  x\n  y\n"))
    assert_equal(1, YAML.load("--- 1\n"))
  end

  def test_scalar_or_flow_collection_as_the_document
    assert_equal("text", YAML.load("text"))
    assert_equal(1, YAML.load("1\n"))
    assert_equal({"a" => 1, "b" => [2]}, YAML.load("{a: 1, b: [2]}\n"))
    assert_equal([1, "x"], YAML.load("[1, x]\n"))
  end

  def test_a_null_document_is_not_an_empty_one
    assert_nil(YAML.load("--- ~\n", fallback: 1))
    assert_nil(YAML.load("---\n", fallback: 1))
    assert_equal(1, YAML.load("", fallback: 1))
    assert_equal(1, YAML.load("# note\n", fallback: 1))
  end

  def test_list_at_the_column_of_its_key
    assert_equal({"r" => 1, "s" => ["a", "b"], "t" => 2}, YAML.load("r: 1\ns:\n- a\n- b\nt: 2\n"))
    assert_equal({"j" => {"r" => 1, "s" => ["a", "b"], "t" => 2}, "u" => 3},
                 YAML.load("j:\n  r: 1\n  s:\n  - a\n  - b\n  t: 2\nu: 3\n"))
  end

  def test_hashes_in_a_list_at_the_column_of_its_key
    yaml = "s:\n- k: 1\n  l: 2\n- k: 3\n  m:\n  - x\n  - y\n  n: 4\nt: 5\n"
    assert_equal({"s" => [{"k" => 1, "l" => 2}, {"k" => 3, "m" => ["x", "y"], "n" => 4}], "t" => 5}, YAML.load(yaml))
    assert_equal([{"k" => ["x"]}, "y"], YAML.load("- k:\n  - x\n- y\n"))
  end

  def test_anchor_on_a_list_at_the_column_of_its_key
    assert_equal({"a" => ["x", "y"], "b" => ["x", "y"]}, YAML.load("a: &l\n- x\n- y\nb: *l\n", aliases: true))
  end

  def test_value_on_the_line_below
    assert_equal({"a" => "text", "b" => 1}, YAML.load("a:\n  text\nb: 1\n"))
    assert_equal({"a" => [1, 2], "b" => {"c" => 3}}, YAML.load("a:\n  [1, 2]\nb:\n  {c: 3}\n"))
    assert_equal({"a" => {"b" => "x: y"}, "c" => 1}, YAML.load("a:\n  b:\n    \"x: y\"\nc: 1\n"))
    assert_equal(["text", {"k" => 1, "l" => 2}], YAML.load("-\n  text\n- k:\n    1\n  l: 2\n"))
    assert_equal({"a" => [1], "b" => [1]}, YAML.load("a: &x\n  [1]\nb:\n  *x\n", aliases: true))
  end

  def test_block_scalar_on_the_line_below
    assert_equal({"a" => "x\ny\n", "b" => 1}, YAML.load("a:\n  |\n  x\n  y\nb: 1\n"))
    assert_equal({"a" => "hi"}, YAML.load("a:\n  !binary |\n    aGk=\n"))
  end

  def test_comment_in_place_of_the_value
    assert_equal({"a" => {"b" => 1}, "c" => ["x"]}, YAML.load("a: # note\n  b: 1\nc: # - y\n  - x\n"))
    assert_equal([{"a" => 1}, {"k" => {"l" => 2}}], YAML.load("- # note\n  a: 1\n- k: # note\n    l: 2\n"))
  end

  def test_a_dash_without_a_space_is_text
    assert_equal({"-a" => 1, "-b c" => 2}, YAML.load("-a: 1\n-b c: 2\n"))
    assert_equal(["-a", "-1b"], YAML.load("- -a\n- -1b\n"))
  end

  def test_binary_tag_on_the_line_of_the_marker
    assert_equal("hi", YAML.load("--- !binary\naGk=\n"))
    assert_equal("hi", YAML.load("--- !!binary # note\n|\n  aGk=\n"))
    assert_equal("bar", YAML.load("--- !foo\nbar\n"))
  end

  def test_a_colon_without_a_space_is_text
    assert_equal("http://host/path", YAML.load("http://host/path"))
    assert_equal({"a" => "http://host"}, YAML.load("a:\n  http://host\n"))
    assert_equal({"a" => 1}, YAML.load("a:\t1\n"))
    assert_equal({"a" => 1}, YAML.load("\"a\":\t1\n"))
  end

  def test_alias_in_a_flow_collection_on_the_line_below
    assert_equal({"a" => [1], "b" => [[1]]}, YAML.load("a: &x [1]\nb:\n  [*x]\n", aliases: true))
    assert_raise(YAML::AliasesNotEnabled) { YAML.load("[*missing]") }
    assert_raise(YAML::AnchorNotDefined) { YAML.load("[*missing]", aliases: true) }
  end

  def test_value_below_a_key_given_before
    assert_equal({"a" => "text", "b" => 2}, YAML.load("a: 1\nb: 2\na:\n  text\n"))
    assert_equal({"a" => ["x", "y"], "b" => 2}, YAML.load("a: 1\nb: 2\na:\n- x\n- y\n"))
  end

  def test_merge_of_a_value_on_the_line_below
    assert_equal({"b" => {"x" => 1}, "a" => {"x" => 1, "y" => 2}},
                 YAML.load("b: &b {x: 1}\na:\n  <<:\n    *b\n  y: 2\n", aliases: true))
    assert_equal({"b" => {"x" => 1}, "c" => {"z" => 3}, "a" => {"x" => 1, "z" => 3, "y" => 2}},
                 YAML.load("b: &b {x: 1}\nc: &c {z: 3}\na:\n  <<:\n    [*b, *c]\n  y: 2\n", aliases: true))
  end

  def test_anchor_alone_on_its_line
    assert_equal(["x", "y"], YAML.load("&r\n- x\n- y\n"))
    assert_equal({"a" => 1}, YAML.load("&r # note\na: 1\n"))
    assert_equal("text", YAML.load("&r\ntext\n"))
    assert_equal({"a" => {"b" => 1}, "c" => {"b" => 1}}, YAML.load("a:\n  &x\n  b: 1\nc: *x\n", aliases: true))
    assert_equal({"a" => [1], "c" => [1]}, YAML.load("a:\n  &x\n  - 1\nc: *x\n", aliases: true))
  end

  def test_anchor_before_a_value_on_the_line_below
    assert_equal({"a" => {"b" => 1}, "c" => {"b" => 1}}, YAML.load("a:\n  &x {b: 1}\nc: *x\n", aliases: true))
    assert_equal({"a" => "b: 1"}, YAML.load("a:\n  &x \"b: 1\"\n"))
    assert_equal("text", YAML.load("&x\ttext\n"))
    assert_equal({"a" => "text"}, YAML.load("a:\n  &x\ttext\n"))
  end
end
