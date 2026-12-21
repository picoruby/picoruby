class RequirementTest < Picotest::Test
  def r(*a)
    Gem::Requirement.new(*a)
  end

  def v(s)
    Gem::Version.new(s)
  end

  def test_operators
    assert_true r("= 1.0").satisfied_by?(v("1.0"))
    assert_false r("= 1.0").satisfied_by?(v("1.0.1"))
    assert_true r("!= 1.0").satisfied_by?(v("1.1"))
    assert_true r("> 1.0").satisfied_by?(v("1.0.1"))
    assert_true r("< 2").satisfied_by?(v("1.9"))
    assert_true r(">= 1.0", "< 2.0").satisfied_by?(v("1.5"))
    assert_false r(">= 1.0", "< 2.0").satisfied_by?(v("2.0"))
    assert_true r("~> 1.2").satisfied_by?(v("1.9"))
    assert_false r("~> 1.2").satisfied_by?(v("2.0"))
    assert_true r("~> 1.2.3").satisfied_by?(v("1.2.9"))
    assert_false r("~> 1.2.3").satisfied_by?(v("1.3.0"))
    assert_true r("1.0").satisfied_by?("1.0")
    assert_true(r(">= 1") === v("2"))
    assert_true(r(">= 1") =~ v("2"))
  end

  def test_default_none_to_s_parse
    assert_true Gem::Requirement.default.none?
    assert_true r.none?
    assert_false r(">= 1").none?
    assert_equal ">= 0", Gem::Requirement.default.to_s
    assert_equal ">= 1.0, < 2.0", r(">= 1.0", "< 2.0").to_s
    assert_equal ["~>", v("1.2")], Gem::Requirement.parse("~> 1.2")
    assert_equal ["=", v("1.2")], Gem::Requirement.parse("1.2")
    assert_equal ["=", v("3")], Gem::Requirement.parse(v("3"))
    assert_raise(ArgumentError) { Gem::Requirement.parse("~> ") }
    req = r(">= 1")
    assert_true Gem::Requirement.create(req).equal?(req)
    assert_equal r(">= 1", "< 2"), Gem::Requirement.create([">= 1", "< 2"])
  end

  def test_dependency
    d = Gem::Dependency.new("rake", "~> 13.0")
    assert_equal "rake", d.name
    assert_equal :runtime, d.type
    assert_true d.match?("rake", "13.2.1")
    assert_false d.match?("rake", "14.0")
    assert_false d.match?("rack", "13.2.1")
    assert_equal "rake (~> 13.0)", d.to_s
    assert_true Gem::Dependency.new("rake").requirement.none?
  end
end
