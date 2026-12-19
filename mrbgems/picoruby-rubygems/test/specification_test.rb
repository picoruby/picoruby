class SpecificationTest < Picotest::Test
  def setup
    Gem::Specification.reset
    @s = Gem::Specification.new("rake", "13.2.1") do |s|
      s.gem_dir = "/g/gems/rake-13.2.1"
      s.add_dependency "minitest", "~> 5.0"
    end
    Gem.loaded_specs["rake"] = @s
  end

  def teardown
    Gem::Specification.reset
  end

  def test_fields
    assert_equal "rake-13.2.1", @s.full_name
    assert_equal "ruby", @s.platform
    assert_equal ["lib"], @s.require_paths
    assert_equal ["/g/gems/rake-13.2.1/lib"], @s.full_require_paths
    assert_equal "minitest", @s.dependencies[0].name
    assert_equal "~> 5.0", @s.dependencies[0].requirement.to_s
    assert_equal Gem::Version.new("13.2.1"), @s.version
    assert_equal "/g/gems/rake-13.2.1", @s.full_gem_path
    p = Gem::Specification.new("nokogiri", "1.16.0")
    p.platform = "arm64-darwin"
    assert_equal "nokogiri-1.16.0-arm64-darwin", p.full_name
    assert_equal [], p.full_require_paths
  end

  def test_find_by_name
    assert_true Gem::Specification.find_by_name("rake").equal?(@s)
    assert_true Gem::Specification.find_by_name("rake", "~> 13.0").equal?(@s)
    assert_raise(Gem::MissingSpecVersionError) { Gem::Specification.find_by_name("rake", "~> 14.0") }
    assert_raise(Gem::MissingSpecError) { Gem::Specification.find_by_name("rack") }
    assert_equal [@s], Gem::Specification.find_all_by_name("rake")
    assert_equal [], Gem::Specification.find_all_by_name("rack")
    assert_equal [@s], Gem::Specification.to_a
  end

  # The loaded specs; a prerelease only when asked for
  def test_latest_specs
    pre = Gem::Specification.new("irb", "1.20.0.pre")
    Gem.loaded_specs["irb"] = pre
    assert_equal [@s], Gem::Specification.latest_specs
    assert_equal [@s, pre], Gem::Specification.latest_specs(true)
  end

  def test_kernel_gem
    assert_true gem("rake")
    assert_true gem("rake", ">= 13")
    error = nil
    begin
      gem("rack")
    rescue Gem::MissingSpecError => e
      error = e
    end
    assert_equal Gem::MissingSpecError, error.class
    assert_equal "rack", error.name
    assert_raise(Gem::MissingSpecVersionError) { gem("rake", "< 1") }
  end
end
