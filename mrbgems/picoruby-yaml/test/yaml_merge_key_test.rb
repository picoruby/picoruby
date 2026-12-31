# << as a merge key, and as a key that is that text
class YAMLMergeKeyTest < Picotest::Test
  def setup
    require "yaml"
  end

  def test_merge_a_block_hash
    assert_equal({"a" => 1, "b" => 3}, YAML.load("<<:\n  a: 1\n  b: 2\nb: 3\n"))
    assert_equal({"a" => 1, "b" => 2}, YAML.load("b: 3\n<<:\n  a: 1\n  b: 2\n"))
    assert_equal({"x" => {"a" => {"c" => 1}, "b" => 2}, "y" => 3},
                 YAML.load("x:\n  <<:\n    a:\n      c: 1\n  b: 2\ny: 3\n"))
    assert_equal([{"a" => 1, "b" => 2}], YAML.load("- <<:\n    a: 1\n  b: 2\n"))
  end

  def test_merge_a_block_list
    doc = "a: &a\n  x: 1\nb: &b\n  x: 2\n  y: 2\nc:\n  <<:\n    - *a\n    - *b\n  z: 3\n"
    assert_equal({"x" => 1, "y" => 2, "z" => 3}, YAML.load(doc, aliases: true)["c"])
    doc = "a: &a {x: 1}\nc:\n  <<:\n  - *a\n  - y: 2\n"
    assert_equal({"x" => 1, "y" => 2}, YAML.load(doc, aliases: true)["c"])
  end

  def test_a_quoted_key_does_not_merge
    ["'<<'", "\"<<\"", "!!str <<", "!!str '<<'", "&x '<<'"].each do |key|
      assert_equal({"<<" => {"a" => 1}, "b" => 2}, YAML.load("#{key}: {a: 1}\nb: 2\n"))
      assert_equal({"<<" => {"a" => 1}, "b" => 2}, YAML.load("#{key}:\n  a: 1\nb: 2\n"))
      assert_equal({"<<" => [{"a" => 1}]}, YAML.load("{#{key}: [{a: 1}]}"))
      assert_equal([{"<<" => {"a" => 1}}], YAML.load("- #{key}: {a: 1}\n"))
    end
  end

  def test_both_keys
    assert_equal({"<<" => 1, "a" => 2}, YAML.load("'<<': 1\n<<: {a: 2}\n"))
    assert_equal({"<<" => {"b" => 1}, "a" => 2}, YAML.load("'<<':\n  b: 1\n<<:\n  a: 2\n"))
  end

  def test_an_alias_in_a_merged_block
    assert_equal({"a" => {}}, YAML.safe_load("a: &a\n  <<:\n    <<: *a\n", aliases: true))
    assert_equal({"a" => {"b" => 1}}, YAML.safe_load("a: &a\n  <<:\n    <<: *a\n  b: 1\n", aliases: true))
    assert_equal([{"b" => 1}], YAML.safe_load("- &a\n  b: 1\n  <<:\n    - *a\n", aliases: true))
  end

  def test_merge_a_hash_into_itself
    assert_equal({"a" => {"b" => 1}}, YAML.load("a: &a\n  b: 1\n  <<: *a\n", aliases: true))
    assert_equal({"a" => {"b" => 1, "c" => 2}}, YAML.load("a: &a\n  b: 1\n  <<: [*a, {c: 2}]\n", aliases: true))
    assert_equal({"a" => {"b" => 1, "c" => 3}},
                 YAML.load("a: &a\n  b: 1\n  <<:\n    - *a\n    - {b: 2, c: 3}\n", aliases: true))
    assert_equal({"a" => {"b" => 2, "c" => 3}},
                 YAML.load("a: &a\n  b: 1\n  <<:\n    - {b: 2, c: 3}\n    - *a\n", aliases: true))
  end

  def test_an_alias_as_a_key_does_not_merge
    assert_equal({"a" => 1, "<<" => {"b" => 2}}, YAML.load("&k <<: {a: 1}\n*k : {b: 2}\n", aliases: true))
  end

  def test_nothing_to_merge
    assert_equal({"<<" => 1}, YAML.load("<<: 1\n"))
    assert_equal({"<<" => nil, "a" => 1}, YAML.load("<<:\na: 1\n"))
    assert_equal({"<<" => [1]}, YAML.load("<<: [1]\n"))
    assert_equal({"<<" => [{"a" => 1}, 2]}, YAML.load("<<:\n  - a: 1\n  - 2\n"))
    assert_equal({}, YAML.load("<<: []\n"))
  end

  def test_dump
    assert_equal("!!str \"<<\": 1\n", YAML.dump({"<<" => 1}))
    [{"<<" => {"a" => 1}}, {"<<" => {}}, {"<<" => [], "b" => 1}, {"b" => [{"<<" => [{"a" => 1}]}]},
     {"<<" => {"<<" => {"<<" => nil}}}].each do |object|
      assert_equal(object, YAML.load(YAML.dump(object)))
    end
    assert_equal({"<<" => {"a" => 1}}, YAML.load(YAML.dump({:<< => {"a" => 1}})))
  end
end
