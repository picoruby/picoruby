class LockfileTest < Picotest::Test
  LOCK = <<~LOCK
    GIT
      remote: https://github.com/rails/rails.git
      revision: 0123456789abcdef0123456789abcdef01234567
      branch: main
      specs:
        activesupport (8.2.0.alpha)
          concurrent-ruby (~> 1.0, >= 1.3.1)
          i18n (>= 1.6, < 2)

    PATH
      remote: ../local
      specs:
        mygem (0.1.0)

    GEM
      remote: https://rubygems.org/
      specs:
        concurrent-ruby (1.3.8)
        i18n (1.14.7)
          concurrent-ruby (~> 1.0)
        nokogiri (1.16.0-arm64-darwin)
          racc (~> 1.4)
        racc (1.8.1)

    PLATFORMS
      arm64-darwin-24
      ruby

    DEPENDENCIES
      activesupport!
      mygem!
      nokogiri (~> 1.16)

    CHECKSUMS
      racc (1.8.1) sha256=abc

    RUBY VERSION
       ruby 4.1.0

    BUNDLED WITH
       2.7.1
  LOCK

  def lock
    @lock ||= Gem::Lockfile.parse(LOCK, "/x/Gemfile.lock")
  end

  def test_sections_and_sources
    assert_equal ["GIT", "PATH", "GEM", "PLATFORMS", "DEPENDENCIES", "CHECKSUMS", "RUBY VERSION", "BUNDLED WITH"], lock.sections
    assert_equal "/x/Gemfile.lock", lock.path
    assert_equal 3, lock.sources.size
    assert_equal [:git, :path, :gem], [lock.sources[0].type, lock.sources[1].type, lock.sources[2].type]
    git = lock.sources[0]
    assert_equal "https://github.com/rails/rails.git", git.remote
    assert_equal "0123456789abcdef0123456789abcdef01234567", git.revision
    assert_equal "main", git.branch
    assert_equal "../local", lock.sources[1].remote
    assert_equal "https://rubygems.org/", lock.sources[2].remote
    assert_equal ["activesupport"], git.specs.map { |s| s.name }
  end

  def test_specs
    assert_equal ["activesupport", "mygem", "concurrent-ruby", "i18n", "nokogiri", "racc"], lock.spec_names
    n = lock.specs["nokogiri"]
    assert_equal "1.16.0", n.version
    assert_equal "arm64-darwin", n.platform
    assert_equal "nokogiri-1.16.0-arm64-darwin", n.full_name
    assert_equal [["racc", ["~> 1.4"]]], n.dependencies
    assert_equal "ruby", lock.specs["racc"].platform
    assert_equal "racc-1.8.1", lock.specs["racc"].full_name
    assert_equal [["concurrent-ruby", ["~> 1.0", ">= 1.3.1"]], ["i18n", [">= 1.6", "< 2"]]], lock.specs["activesupport"].dependencies
    assert_equal :gem, lock.specs["i18n"].source.type
    assert_equal :git, lock.specs["activesupport"].source.type
    assert_equal :path, lock.specs["mygem"].source.type
    assert_equal [], lock.specs["mygem"].dependencies
  end

  def test_dependencies_platforms_versions
    assert_equal({ "activesupport" => [], "mygem" => [], "nokogiri" => ["~> 1.16"] }, lock.dependencies)
    assert_equal ["activesupport", "mygem"], lock.pinned
    assert_equal ["arm64-darwin-24", "ruby"], lock.platforms
    assert_equal "2.7.1", lock.bundled_with
    assert_equal "ruby 4.1.0", lock.ruby_version
  end

  # One gem on several platform lines, and a pinned dependency that carries
  # a requirement, as Bundler writes them
  def test_platform_variants_and_pinned_requirement
    text = "GEM\n  remote: https://rubygems.org/\n  specs:\n    nokogiri (1.16.7-aarch64-linux)\n    nokogiri (1.16.7-arm64-darwin)\n    nokogiri (1.16.7-x86_64-linux)\n    racc (1.6.0)\n    racc (1.6.0-java)\n\nDEPENDENCIES\n  mongoid (~> 9.0)!\n  nokogiri\n"
    l = Gem::Lockfile.parse(text)
    assert_equal ["nokogiri", "racc"], l.spec_names
    assert_equal ["aarch64-linux", "arm64-darwin", "x86_64-linux"], l.variants("nokogiri").map { |v| v.platform }
    assert_equal "aarch64-linux", l.specs["nokogiri"].platform
    assert_equal ["ruby", "java"], l.variants("racc").map { |v| v.platform }
    assert_equal [], l.variants("nothing")
    assert_equal({ "mongoid" => ["~> 9.0"], "nokogiri" => [] }, l.dependencies)
    assert_equal ["mongoid"], l.pinned
  end

  def test_crlf_and_unknown_section
    crlf = Gem::Lockfile.parse(LOCK.gsub("\n", "\r\n"))
    assert_equal lock.spec_names, crlf.spec_names
    assert_equal "2.7.1", crlf.bundled_with
    assert_nil crlf.path
    odd = Gem::Lockfile.parse("GEM\n  remote: https://rubygems.org/\n  specs:\n    racc (1.8.1)\n\nSOMETHING NEW\n  a line\n\nDEPENDENCIES\n  racc\n")
    assert_equal ["GEM", "SOMETHING NEW", "DEPENDENCIES"], odd.sections
    assert_equal ["racc"], odd.spec_names
  end
end
