# What CRuby's YAML adds to Object, and its tables of types
require "yaml"

class YAMLCoreExtTest < Picotest::Test
  class Point
  end

  def test_to_yaml
    assert_equal(YAML.dump({"a" => [1, "x"]}), {"a" => [1, "x"]}.to_yaml)
    assert_equal(YAML.dump([1, 2]), [1, 2].to_yaml)
    assert_equal(YAML.dump("text"), "text".to_yaml)
    assert_equal(YAML.dump(1), 1.to_yaml)
    assert_equal({"a" => {"b" => true}}, YAML.load({"a" => {"b" => true}}.to_yaml))
  end

  def test_to_yaml_takes_options
    assert_equal([1].to_yaml, [1].to_yaml({}))
    assert_equal([1].to_yaml, [1].to_yaml(line_width: -1))
  end

  def test_yaml_tag
    Point.yaml_tag("!point")
    assert_equal("!point", YAML.dump_tags[Point])
    assert_equal(Point.to_s, YAML.load_tags["!point"])
    YAML.dump_tags.delete(Point)
    YAML.load_tags.delete("!point")
  end

  def test_domain_types
    YAML.add_builtin_type("omap") { |_type, value| value }
    assert_equal("tag:yaml.org,2002:omap", YAML.domain_types["tag:yaml.org,2002:omap"][0])
    YAML.add_domain_type("example.com,2002", "foo") { |_type, value| value }
    assert_equal("tag:example.com,2002:foo", YAML.domain_types["tag:example.com,2002:foo"][0])
    assert_equal("tag:example.com,2002:foo", YAML.domain_types["tag:foo"][0])
    YAML.remove_type("tag:yaml.org,2002:omap")
    YAML.remove_type("tag:example.com,2002:foo")
    YAML.remove_type("tag:foo")
    assert_equal(0, YAML.domain_types.size)
  end
end
