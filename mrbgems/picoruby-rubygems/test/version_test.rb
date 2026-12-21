class VersionTest < Picotest::Test
  def v(s)
    Gem::Version.new(s)
  end

  def test_correct_and_malformed
    assert_true Gem::Version.correct?("1.2.3")
    assert_true Gem::Version.correct?("1.0.a")
    assert_true Gem::Version.correct?("2.0.0-rc.1")
    assert_false Gem::Version.correct?("1..0")
    assert_false Gem::Version.correct?("a.1")
    assert_raise(ArgumentError) { v("1..0") }
    assert_equal "1.0", v("1.0 ").version
  end

  def test_segments_and_prerelease
    assert_equal [1, 2, 3], v("1.2.3").segments
    assert_equal [1, 0, "a"], v("1.0.a").segments
    assert_equal [2, 0, 0, "pre", "rc", 1], v("2.0.0-rc.1").segments
    assert_true v("1.0.a").prerelease?
    assert_false v("1.0").prerelease?
  end

  def test_ordering
    assert_true v("1.0") < v("1.0.1")
    assert_true v("1.0.a") < v("1.0")
    assert_true v("1.0.b") > v("1.0.a")
    assert_equal 0, v("1.0") <=> v("1.0.0")
    assert_true v("1.10") > v("1.9")
    assert_true v("2.0.0.pre.1") < v("2.0.0")
    assert_equal 1, v("1.1") <=> "1.0"
    assert_nil v("1.0") <=> 1
    assert_true v("1.0") == v("1.0")
    assert_true v("1.0").eql?(v("1.0"))
    assert_equal v("1.0").hash, v("1.0").hash
  end

  # as CRuby 4.1 has them
  def test_canonical_segments
    assert_equal [1, "a"], v("1.0.0.a").canonical_segments
    assert_equal [1, "a"], v("1.a.0").canonical_segments
    assert_equal [0, 0, 1, "b"], v("0.0.1.b").canonical_segments
    assert_equal [1, "a", 0, 1], v("1.0.a.0.1").canonical_segments
    assert_equal [10], v("10.0").canonical_segments
    assert_equal [1, "pre", "rc", 1], v("1.0.0-rc1").canonical_segments
    assert_equal [0], v("0").canonical_segments
    assert_equal [0], v("0.0").canonical_segments
    assert_equal ["a"], v("0.a").canonical_segments
  end

  def test_compare_by_canonical_segments
    assert_equal 0, v("1.0.0.a") <=> v("1.a")
    assert_equal 0, v("1.a.0") <=> v("1.a")
    assert_equal 0, v("1.0.a.1") <=> v("1.a.1")
    assert_equal 0, v("1.0.b1") <=> v("1.0.b.1")
    assert_equal 0, v("1-1") <=> v("1.pre.1")
    assert_equal(-1, v("1.0.a.2") <=> v("1.0.a.10"))
    assert_equal(-1, v("1.0.a") <=> v("1.0.0.0"))
    assert_equal(-1, v("0.0.1.b") <=> v("0.0.1"))
    assert_equal 1, v("1.0.0.1") <=> v("1.0")
    assert_nil v("1.0") <=> "x.y"
  end

  def test_release_bump_recommendation
    assert_equal "1.0", v("1.0.a").release.version
    assert_equal "1.0", v("1.0").release.version
    assert_equal "1.3", v("1.2.3").bump.version
    assert_equal "2", v("1").bump.version
    assert_equal "2", v("1.2.a").bump.version   # the tag goes, then the last number, as CRuby
    assert_equal [1], v("1.0.0").canonical_segments
    assert_equal "~> 1.2", v("1.2.3").approximate_recommendation
    assert_equal "~> 1.0", v("1").approximate_recommendation
    assert_equal ">= 1.2.a", v("1.2.a").approximate_recommendation
  end

  def test_create_and_ruby_version
    assert_nil Gem::Version.create(nil)
    assert_equal "1.2", Gem::Version.create("1.2").version
    x = v("3")
    assert_true Gem::Version.create(x).equal?(x)
    assert_true Gem.ruby_version.is_a?(Gem::Version)
    assert_equal '#<Gem::Version "1.2">', v("1.2").inspect
  end
end
