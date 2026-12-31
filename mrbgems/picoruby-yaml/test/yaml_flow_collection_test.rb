# [ ] and { }: in a list, over several lines and with quotes in them
class YAMLFlowCollectionTest < Picotest::Test
  def setup
    require "yaml"
  end

  def test_in_a_list
    assert_equal([{"a" => 1, "b" => 2}, 3], YAML.load("- {a: 1, b: 2}\n- 3\n"))
    assert_equal([{"a" => 1}, 2], YAML.load("- {a: 1} # note\n- 2\n"))
    assert_equal([["a", {"b" => 1}]], YAML.load("- [a, {b: 1}]\n"))
    assert_equal([{"a" => 1}, {"a" => 1}], YAML.load("- &x {a: 1}\n- *x\n", aliases: true))
    assert_equal({"l" => [{"a" => 1}, {"a" => 2}]}, YAML.load("l:\n  - {a: 1}\n  - {a: 2}\n"))
  end

  def test_several_lines
    assert_equal({"a" => [1, 2], "b" => 3}, YAML.load("a: [1,\n  2]\nb: 3\n"))
    assert_equal({"a" => [1, 2], "b" => 3}, YAML.load("a: [\n  1,\n  2,\n]\nb: 3\n"))
    assert_equal({"a" => [1, 2], "b" => 3}, YAML.load("a: [1\n  , 2]\nb: 3\n"))
    assert_equal({"a" => {"x" => 1, "y" => 2}, "b" => 3}, YAML.load("a: {\n  x: 1,\n  y: 2\n}\nb: 3\n"))
    assert_equal({"a" => {"x" => 1, "y" => [2, 3]}}, YAML.load("a: {x:\n  1, y: [2,\n  3]}\n"))
    assert_equal({"a" => [1, 2], "b" => 3}, YAML.load("a: [1,\r\n  2]\r\nb: 3\r\n"))
    assert_equal({"a" => [], "b" => {}}, YAML.load("a: [\n]\nb: {\n}\n"))
  end

  def test_several_lines_in_each_place
    # on the line below its key
    assert_equal({"a" => [1, 2], "b" => 3}, YAML.load("a:\n  [1,\n  2]\nb: 3\n"))
    # as an item, and in one
    assert_equal([{"a" => 1, "b" => 2}, 3], YAML.load("- {a: 1,\n   b: 2}\n- 3\n"))
    assert_equal([{"a" => [1, 2], "b" => 3}], YAML.load("- a: [1,\n     2]\n  b: 3\n"))
    assert_equal([[[1, 2], 3]], YAML.load("- - [1,\n     2]\n  - 3\n"))
    # as the document
    assert_equal([1, 2], YAML.load("[1,\n2]\n"))
    assert_equal({"a" => 1, "b" => 2}, YAML.load("--- {a: 1,\nb: 2}\n...\n"))
    # after an anchor
    assert_equal({"a" => [1, 2], "b" => [1, 2]}, YAML.load("a: &x [1,\n  2]\nb: *x\n", aliases: true))
  end

  def test_comments_and_empty_lines
    assert_equal({"a" => [1, 2], "b" => 3}, YAML.load("a: [ # one ]\n  1, # two\n  # three\n\n  2] # four\nb: 3\n"))
    assert_equal({"a" => ["x#y", "# z"]}, YAML.load("a: [x#y,\n  \"# z\"]\n"))
  end

  def test_a_comment_without_a_space_before_it
    assert_equal({"a" => [1, 2], "b" => 3}, YAML.load("a: [# one, ]\n  1,# two\n  2]# three\nb: 3\n"))
    assert_equal([[1], "x", 2], YAML.load("[[1]# one, ]\n, \"x\"# two, ]\n, 2]\n"))
    assert_equal({"a" => 1, "b" => 2}, YAML.load("{\"a\":# one, }\n  1,# two\n  b: 2}\n"))
    assert_equal([{"a" => 1}, 2], YAML.load("- {a: 1}# note\n- 2\n"))
    assert_equal(["a:#b", "don't# c"], YAML.load("[a:#b,\n  don't# c]\n"))
  end

  def test_scalars_of_several_lines
    assert_equal({"a" => ["foo bar", 1]}, YAML.load("a: [foo\n  bar, 1]\n"))
    assert_equal({"a" => ["foo\nbar", 1]}, YAML.load("a: [foo\n\n  bar, 1]\n"))
    assert_equal(["foo\n:bar", {"a" => "b\n:c"}], YAML.load("[foo\n\n  :bar, {a: b\n\n  :c}]\n"))
    assert_equal({"a" => ["foo # bar", "x\ny"]}, YAML.load("a: [\"foo\n  # bar\", 'x\n\n  y']\n"))
    assert_equal({"a" => ["foobar", "x  y"]}, YAML.load("a: [\"foo\\\n  bar\", \"x\\ \n  y\"]\n"))
  end

  def test_a_quote_in_a_plain_scalar
    assert_equal(["don't", "b"], YAML.load("[don't, b]\n"))
    assert_equal({"a" => ["don't", "it's 'x"], "b" => 1}, YAML.load("a: [don't,\n  it's 'x]\nb: 1\n"))
    assert_equal({"k" => "it's", "j" => "a, b"}, YAML.load("{k: it's, \"j\":\"a, b\"}\n"))
    assert_equal(["a':'", "b\":\"c"], YAML.load("[a':', b\":\"c]\n"))
    assert_equal({"a" => "b, c", "d" => "e, f"}, YAML.load("{'a':'b, c', \"d\":\"e, f\"}\n"))
    assert_equal(["a, b", "c, d"], YAML.load("[&a:b \"a, b\", &c:d 'c, d']\n"))
    assert_equal({"k" => "a, b"}, YAML.load("{\"k\":&x 'a, b'}\n"))
    assert_equal(["it's", "a, b"], YAML.load("['it''s', &x \"a, b\"]\n"))
  end

  def test_not_closed
    ["a: [1\nb: 2\n", "a: [1", "[1,\n--- 2]\n", "- {a: 1\n- 2\n", "a: [\"1]\n", "a: [1\n  ] x\n"].each do |yaml|
      assert_raise(YAML::SyntaxError) { YAML.load(yaml) }
    end
  end
end
