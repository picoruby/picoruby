class RegexpUnionTest < Picotest::Test
  # there is nothing to join
  def test_union_of_one_regexp_is_that_regexp
    re = Regexp.new("token", Regexp::IGNORECASE)
    assert_equal re.object_id, Regexp.union(re).object_id
    assert_equal re.object_id, Regexp.union([re]).object_id
    assert_equal "token", Regexp.union(re).source
  end

  def test_union_of_one_string_escapes_it
    assert_equal "a\\.b", Regexp.union("a.b").source
    assert_equal "(?-mix:a)|b\\.", Regexp.union(/a/, "b.").source
  end

  # alone a Symbol stands for its name; among others only Strings and
  # Regexps count, as in CRuby
  def test_union_of_one_symbol
    assert_equal "json", Regexp.union(:json).source
    assert_equal "a\\.b", Regexp.union([:"a.b"]).source
    assert_raise(TypeError) { Regexp.union(:a, "b") }
    assert_raise(TypeError) { Regexp.union(nil) }
  end

  class Named
    def to_str
      "x."
    end
  end

  def test_union_asks_to_str
    assert_equal "x\\.", Regexp.union(Named.new).source
    assert_equal "a|x\\.", Regexp.union("a", Named.new).source
  end
end
