# Tags. Every expected value here is what CRuby's YAML.load gives. !binary is
# in yaml_block_scalar_test.rb.
class YAMLTagTest < Picotest::Test
  def setup
    require "yaml"
  end

  def test_before_a_value
    assert_equal({"a" => "bar", "b" => 1, "c" => true, "d" => nil},
                 YAML.load("a: !foo bar\nb: !foo 1\nc: !foo true # note\nd: !foo ~\n"))
    assert_equal({"a" => "x", "b" => 1}, YAML.load("a: ! 'x'\nb: ! 1\n"))
    assert_equal({"a" => [1, 2], "b" => {"c" => 1}}, YAML.load("a: !foo [1, 2]\nb: !!map {c: 1}\n"))
    assert_equal({"a" => [1, 2], "b" => 3}, YAML.load("a: !foo [1,\n  2]\nb: 3\n"))
    assert_equal(["a", [1], {"b" => 1}], YAML.load("- !foo a\n- !foo [1]\n- !foo {b: 1}\n"))
    assert_equal({"a" => "b c"}, YAML.load("a: !foo b\n  c\n"))
    assert_equal("bar", YAML.load("!foo bar\n"))
    assert_equal([1], YAML.load("--- !foo [1]\n"))
    assert_equal({"a" => "x"}, YAML.load("a: !<tag:x,2000:y> x\n"))
  end

  def test_with_no_value
    assert_equal({"a" => nil, "b" => 1}, YAML.load("a: !foo\nb: 1\n"))
    assert_equal({"a" => nil, "b" => nil}, YAML.load("a: ! # note\nb: !!null\n"))
    assert_equal([nil, 2], YAML.load("- !foo\n- 2\n"))
  end

  def test_before_the_lines_of_its_node
    assert_equal({"k" => {"a" => 1}, "z" => 1}, YAML.load("k: !foo\n  a: 1\nz: 1\n"))
    assert_equal({"k" => [1], "z" => 1}, YAML.load("k: !foo\n  - 1\nz: 1\n"))
    assert_equal({"k" => [1], "z" => 1}, YAML.load("k: !foo # note\n- 1\nz: 1\n"))
    assert_equal({"k" => "bar", "z" => 1}, YAML.load("k: !foo\n  bar\nz: 1\n"))
    assert_equal({"k" => {"a" => 1}, "z" => 1}, YAML.load("k:\n  !foo\n  a: 1\nz: 1\n"))
    assert_equal([{"a" => 1, "b" => 2}, [3], 4], YAML.load("- !foo\n  a: 1\n  b: 2\n- !foo\n  - 3\n- 4\n"))
    assert_equal([{"k" => {"a" => 1}, "l" => 2}], YAML.load("- k: !foo\n    a: 1\n  l: 2\n"))
    assert_equal({"a" => 1}, YAML.load("!foo\na: 1\n"))
    assert_equal({"a" => 1}, YAML.load("--- !foo # note\na: 1\n"))
  end

  def test_with_an_anchor
    ["!foo &x", "&x !foo"].each do |props|
      assert_equal({"k" => [1], "j" => [1]}, YAML.load("k: #{props} [1]\nj: *x\n", aliases: true))
      assert_equal({"k" => nil, "j" => nil}, YAML.load("k: #{props}\nj: *x\n", aliases: true))
      assert_equal({"k" => {"a" => 1}, "j" => {"a" => 1}}, YAML.load("k: #{props}\n  a: 1\nj: *x\n", aliases: true))
      assert_equal([[1], [1]], YAML.load("- #{props}\n  - 1\n- *x\n", aliases: true))
      assert_equal({"a" => 1}, YAML.load("--- #{props}\na: 1\n"))
    end
    assert_equal({"k" => "1", "j" => "1"}, YAML.load("k: !!str &x 1\nj: *x\n", aliases: true))
  end

  def test_str
    assert_equal(["1", "true", "~", ":a", "1", ""],
                 YAML.load("- !!str 1\n- !!str true # note\n- !!str ~\n- !!str :a\n- !!str '1'\n- !!str\n"))
    assert_equal({"a" => "1", "b" => "2 3"}, YAML.load("a: !!str\n  1\nb: !!str 2\n  3\n"))
    assert_equal({"a" => "hi"}, YAML.load("a: !binary\n  aGk=\n"))
    assert_equal("1", YAML.load("--- !!str\n1\n"))
    assert_equal("1", YAML.load("!!str\n1\n"))
  end

  def test_int_float_bool_and_null
    assert_equal([3, 3, "x"], YAML.load("- !!int 3\n- !!int '3'\n- !!int x\n"))
    assert_equal([3.0, 1.5, 1.5], YAML.load("- !!float 3\n- !!float 1.5\n- !!float '1.5'\n"))
    assert_equal([true, false, nil], YAML.load("- !!bool true\n- !!bool 'false'\n- !!null '~'\n"))
  end

  def test_a_scalar_tag_on_the_line_above
    assert_equal({"a" => 3.0, "b" => 3}, YAML.load("a: !!float\n  3\nb: !!int # note\n\n  '3'\n"))
    assert_equal({"a" => true, "b" => nil}, YAML.load("a: !!bool\n  'true'\nb: !!null\n  '~'\n"))
    assert_equal({"a" => 3.0, "b" => 3.0}, YAML.load("a: !!float &x\n  3\nb: *x\n", aliases: true))
    assert_equal([nil, {"a" => nil, "b" => 1}], YAML.load("- !!bool\n- a: !!int\n  b: 1\n"))
    assert_equal(3.0, YAML.load("--- !!float\n3\n"))
  end

  def test_float_is_a_float
    # 3 == 3.0
    ["!!float 3", "!!float '3'", "!!float\n  3", "!!float &x\n  3", "!!float\n  &x\n  3"].each do |node|
      assert_equal(Float, YAML.load("a: #{node}\n")["a"].class)
    end
    assert_equal(Float, YAML.load("a: !!float &x\n  3\nb: *x\n", aliases: true)["b"].class)
    assert_equal(Float, YAML.load("--- !!float\n3\n").class)
  end

  def test_an_anchor_on_a_line_of_its_own
    assert_equal({"a" => {"k" => 1}, "z" => 2}, YAML.load("a: !!int\n  &x\n  k: 1\nz: 2\n"))
    assert_equal({"a" => [1], "z" => [1]}, YAML.load("a: !!int\n  &x # note\n  - 1\nz: *x\n", aliases: true))
    assert_equal([3, 2, 3], YAML.load("- !!int\n  &x # note\n  3\n- 2\n- *x\n", aliases: true))
    assert_equal({"a" => {"k" => 1}, "z" => 2}, YAML.load("a: !foo\n  &x\n  k: 1\nz: 2\n"))
  end

  def test_an_empty_scalar
    assert_equal({"a" => nil, "b" => nil}, YAML.load("a: !!null ''\nb: !!int \"\"\n"))
    assert_equal("", YAML.load("!!str\n"))
    assert_equal("", YAML.load("--- !!str\n...\n"))
    assert_equal(nil, YAML.load("--- !!int\n"))
  end

  def test_a_scalar_tag_above_a_list_or_a_mapping
    assert_equal({"a" => [1], "b" => [2], "c" => 3}, YAML.load("a: !!str\n  - 1\nb: !!int\n- 2\nc: 3\n"))
    assert_equal([{"k" => 1, "l" => 2}, "", 3], YAML.load("- !!int\n  k: 1\n  l: 2\n- !!str\n- 3\n"))
    assert_equal([{"a" => {"k" => 1}, "b" => 2}], YAML.load("- a: !!int\n    k: 1\n  b: 2\n"))
    assert_equal([1], YAML.load("--- !!str\n- 1\n"))
  end

  def test_in_a_flow_collection
    assert_equal(["a", "1", [2], nil], YAML.load("[!foo a, !!str 1, !foo [2], !foo ]\n"))
    assert_equal({"a" => "1", "b" => nil, "c" => {"d" => 1}}, YAML.load("{a: !!str 1, b: !foo , c: !foo {d: 1}}\n"))
    assert_equal(["a", "a"], YAML.load("[!foo &x a, *x ]\n", aliases: true))
  end

  def test_a_string_that_looks_like_a_tag
    assert_equal({"a" => "!foo b", "b" => "c !foo"}, YAML.load("a: '!foo b'\nb: c !foo\n"))
    assert_equal(["!foo b", "!"], YAML.load(YAML.dump(["!foo b", "!"])))
  end
end
