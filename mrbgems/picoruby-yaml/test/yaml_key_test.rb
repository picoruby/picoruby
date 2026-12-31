# Keys of block mappings. Every expected value here is what CRuby's YAML.load
# gives, but that a key is always a String.
class YAMLKeyTest < Picotest::Test
  def setup
    require "yaml"
  end

  def test_a_space_after_a_quoted_key
    assert_equal({"a" => 1, "b c" => 2}, YAML.load("'a' : 1\n\"b c\"\t: 2\n"))
    assert_equal({"a" => {"b" => 1}, "c" => 2}, YAML.load("\"a\" :\n  'b' : 1\nc: 2\n"))
    assert_equal([{"a" => 1, "b" => 2}, "c"], YAML.load("- 'a' : 1\n  b: 2\n- 'c'\n"))
    assert_equal({"a: b" => 1}, YAML.load("'a: b' : 1\n"))
  end

  def test_an_anchor_on_a_key
    assert_equal({"a" => 1, "b" => "a"}, YAML.load("&x a: 1\nb: *x\n", aliases: true))
    assert_equal({"a" => 1, "b" => 2, "c" => "b"}, YAML.load("a: 1\n&x b: 2\nc: *x\n", aliases: true))
    assert_equal({"a: b" => 1, "c" => "a: b"}, YAML.load("&x 'a: b': 1\nc: *x\n", aliases: true))
    assert_equal([{"a" => 1, "b" => 2}, "a"], YAML.load("- &x a: 1\n  b: 2\n- *x\n", aliases: true))
    assert_equal({"k" => {"a" => {"b" => 1}}, "j" => "a"}, YAML.load("k:\n  &x a:\n    b: 1\nj: *x\n", aliases: true))
    assert_equal({"k" => {"a" => 1}, "j" => {"a" => 1}, "l" => "a"},
                 YAML.load("k: &x\n  &y a: 1\nj: *x\nl: *y\n", aliases: true))
    assert_equal({"a" => [1, 2], "b" => "a"}, YAML.load("&x a: [1,\n  2]\nb: *x\n", aliases: true))
    assert_equal({"a" => 1, "b" => 2}, YAML.load("&x <<: {a: 1}\nb: 2\n"))
  end

  def test_a_tag_on_a_key
    assert_equal({"a" => 1, "b" => 2}, YAML.load("!foo a: 1\n! b: 2\n"))
    assert_equal({"1" => 2}, YAML.load("!!str 1: 2\n"))
    assert_equal({"hi" => 2, "a" => "hi"}, YAML.load("!binary &x aGk=: 2\na: *x\n", aliases: true))
    assert_equal([{"a: b" => 1, "c" => 2}], YAML.load("- !foo 'a: b': 1\n  c: 2\n"))
    assert_equal({"a" => 1, "b" => "a"}, YAML.load("!foo &x a: 1\nb: *x\n", aliases: true))
    assert_equal({"!foo" => 1, "&x a" => 2}, YAML.load("'!foo': 1\n\"&x a\": 2\n"))
  end

  def test_an_alias_as_a_key
    assert_equal({"a" => "b", "b" => 2}, YAML.load("a: &x b\n*x : 2\n", aliases: true))
    assert_equal(["k", {"k" => 2}], YAML.load("- &y k\n- *y : 2\n", aliases: true))
    assert_raise(YAML::AliasesNotEnabled) { YAML.load("a: &x b\n*x : 2\n") }
  end

  def test_an_alias_of_a_node_with_no_value_as_a_key
    # the key of nil, which is a String here
    assert_equal({"a" => nil, "" => 1}, YAML.load("a: &x\n*x : 1\n", aliases: true))
    assert_equal([{"a" => nil, "" => 1}], YAML.load("- a: &x\n  *x : 1\n", aliases: true))
  end

  def test_an_anchor_names_the_value_of_the_key
    assert_equal({"1" => 2, "b" => "1"}, YAML.load("&x !!str 1: 2\nb: *x\n", aliases: true))
    assert_equal({"1" => 2, "b" => "1"}, YAML.load("!!str &x 1: 2\nb: *x\n", aliases: true))
    assert_equal({"1" => 2, "b" => 1}, YAML.load("&x 1: 2\nb: *x\n", aliases: true))
    assert_equal(Float, YAML.load("&x !!float 1: 2\nb: *x\n", aliases: true)["b"].class)
    assert_equal({"" => 1, "b" => nil}, YAML.load("&x : 1\nb: *x\n", aliases: true))
    assert_equal({"1" => 2, "b" => "1"}, YAML.load("{&x !!str 1: 2, b: *x}\n", aliases: true))
  end

  def test_a_flow_collection_as_a_block_key
    # a key is a String
    assert_equal({"{a: 1}" => 2, "[b, c]" => 3}, YAML.load("{a: 1}: 2\n[b, c]: 3\n"))
  end
end
