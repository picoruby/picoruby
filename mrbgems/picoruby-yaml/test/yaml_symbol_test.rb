# Dumping Symbols, so that they load as they were
class YAMLSymbolTest < Picotest::Test
  def setup
    require "yaml"
  end

  def test_dump_a_symbol
    assert_equal("a: :b\n", YAML.dump({"a" => :b}))
    assert_equal("- :a\n- :b?\n- :c_d\n", YAML.dump([:a, :b?, :c_d]))
    assert_equal(":a", YAML.dump(:a))
  end

  def test_round_trip
    names = ["a", "a b", "1", "true", "nil", "a: b", "a:", ":a", "#x", "a #b", "a#b", "", " a ", "a\nb", "a\tb",
             "-", "+", "[]", "'q'", "\"q\"", "a\\b", "~", "!x", "&x", "*x", "a?", "b!", "c=", "a-b", "_", "あ", "aあ"]
    names.each do |name|
      sym = name.to_sym
      assert_equal([sym], YAML.load(YAML.dump([sym])))
      assert_equal({"k" => sym, "l" => [sym]}, YAML.load(YAML.dump({"k" => sym, "l" => [sym]})))
      assert_equal(sym, YAML.load(YAML.dump(sym)))
      assert_equal({name => 1}, YAML.load(YAML.dump({sym => 1})))
    end
  end

  def test_a_string_stays_a_string
    assert_equal([":a", "a"], YAML.load(YAML.dump([":a", "a"])))
  end

  def test_load_the_symbol_tag
    assert_equal([:a, :"a b", :"1", :":a", :"x: y"],
                 YAML.load("- !ruby/symbol a\n- !ruby/sym a b # note\n- !ruby/symbol 1\n- !ruby/symbol :a\n- !ruby/symbol 'x: y'\n"))
    assert_equal({"a" => :b, "c" => 1}, YAML.load("a: !ruby/symbol\n  b\nc: 1\n"))
    assert_raise(YAML::DisallowedClass) { YAML.safe_load("a: !ruby/symbol b\n") }
  end
end
