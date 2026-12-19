class GemTest < Picotest::Test
  # Gem.paths also takes Bundler's path: from the .bundle/config next to
  # the Gemfile.lock found from the working directory, BUNDLE_PATH or the
  # user's config. CI writes one into the checkout's .bundle/config, so
  # each test points them all at nothing, and teardown puts them back.
  BUNDLE_KEYS = ["BUNDLE_GEMFILE", "BUNDLE_APP_CONFIG", "BUNDLE_USER_CONFIG", "BUNDLE_PATH"]

  def setup
    @bundle_env = {}
    BUNDLE_KEYS.each { |k| @bundle_env[k] = ENV[k] }
    ENV["BUNDLE_GEMFILE"] = "/nonexistent/picoruby-rubygems-test/Gemfile"
    ENV["BUNDLE_USER_CONFIG"] = "/nonexistent/picoruby-rubygems-test/config"
    ENV.delete("BUNDLE_APP_CONFIG")
    ENV.delete("BUNDLE_PATH")
    Gem.clear_paths
  end

  def teardown
    ENV.delete("GEM_PATH")
    ENV.delete("GEM_HOME")
    BUNDLE_KEYS.each do |k|
      if @bundle_env[k]
        ENV[k] = @bundle_env[k]
      else
        ENV.delete(k)
      end
    end
    Gem.clear_paths
  end

  def test_error_tree
    assert_true Gem::Exception.ancestors.include?(RuntimeError)
    assert_true Gem::LoadError.ancestors.include?(LoadError)
    assert_equal Gem::LoadError, Gem::MissingSpecError.superclass
    assert_equal Gem::MissingSpecError, Gem::MissingSpecVersionError.superclass
    assert_equal Gem::LoadError, Gem::ConflictError.superclass
    assert_equal Gem::Exception, Gem::GemNotFoundException.superclass
  end

  def test_platform
    assert_equal "ruby", Gem::Platform::RUBY
    local = Gem::Platform.local
    assert_equal Gem::Platform, local.class
    assert_equal Gem::Platform.new(RUBY_PLATFORM.downcase), local
    assert_false "unknown" == local.os if RUBY_PLATFORM =~ /darwin|linux/i
    assert_equal ["ruby", local], Gem.platforms
    assert_equal false, Gem.win_platform?
  end

  # each as CRuby 4.1's Gem::Platform.new reads it: [cpu, os, version], to_s
  def test_platform_parsing
    [
      ["arm64-darwin24", ["arm64", "darwin", "24"], "arm64-darwin-24"],
      ["x86_64-linux", ["x86_64", "linux", nil], "x86_64-linux"],
      ["x86_64-linux-musl", ["x86_64", "linux", "musl"], "x86_64-linux-musl"],
      ["aarch64-linux-gnu", ["aarch64", "linux", "gnu"], "aarch64-linux-gnu"],
      ["x86_64-freebsd14", ["x86_64", "freebsd", "14"], "x86_64-freebsd-14"],
      ["x64-mingw-ucrt", ["x64", "mingw", "ucrt"], "x64-mingw-ucrt"],
      ["x64-mingw32", ["x64", "mingw32", nil], "x64-mingw32"],
      ["i386-mswin32", ["x86", "mswin32", nil], "x86-mswin32"],
      ["universal-darwin", ["universal", "darwin", nil], "universal-darwin"],
      ["java", [nil, "java", nil], "java"],
      ["wasm32-wasi", ["wasm32", "wasi", nil], "wasm32-wasi"],
      ["x86_64-openbsd7.5", ["x86_64", "openbsd", "7.5"], "x86_64-openbsd-7.5"],
      ["sparc-solaris2.10", ["sparc", "solaris", "2.10"], "sparc-solaris-2.10"],
    ].each do |arch, parts, str|
      platform = Gem::Platform.new(arch)
      assert_equal parts, platform.to_a
      assert_equal str, platform.to_s
    end
    assert_equal ["arm64", "darwin", "24"], Gem::Platform.new(["arm64", "darwin", "24"]).to_a
  end

  def test_platform_matching
    darwin = Gem::Platform.new("arm64-darwin24")
    assert_true Gem::Platform.new("arm64-darwin") === darwin
    assert_true darwin === Gem::Platform.new("universal-darwin")
    assert_false Gem::Platform.new("x86_64-linux") === darwin
    assert_true Gem::Platform.new("x86_64-linux") === Gem::Platform.new("x86_64-linux-gnu")
    assert_nil darwin === "arm64-darwin24"
    assert_true darwin == Gem::Platform.new("arm64-darwin-24")
  end

  def test_ruby
    assert_true Gem.ruby.is_a?(String)
    assert_true Gem.loaded_specs.is_a?(Hash)
    assert_equal "0.1.0", Gem::VERSION
  end

  # No gem is left to activate after Gem.setup, as CRuby answers for a
  # path that no installed gem has
  def test_try_activate
    assert_false Gem.try_activate("irb/lc/ja_JP.UTF-8/error.rb")
  end

  def test_paths_from_env
    ENV["GEM_PATH"] = "/g/one:/g/two"
    ENV["GEM_HOME"] = "/g/home"
    Gem.clear_paths
    assert_equal Gem::PathSupport, Gem.paths.class
    assert_equal "/g/home", Gem.paths.home
    assert_equal ["/g/one", "/g/two", "/g/home"], Gem.paths.path
    assert_equal ["/g/one", "/g/two", "/g/home"], Gem.path
    assert_equal "/g/home", Gem.dir
  end

  # no GEM_HOME and no default directory of its own: the first of GEM_PATH
  def test_home_without_gem_home
    ENV["GEM_PATH"] = "/g/one:/g/two"
    Gem.clear_paths
    assert_equal "/g/one", Gem.dir
    assert_equal ["/g/one", "/g/two"], Gem.path
  end

  def test_paths_empty_without_env
    Gem.clear_paths
    assert_equal [], Gem.path
    assert_nil Gem.dir
  end

  def test_paths_from_a_hash
    Gem.paths = { "GEM_HOME" => "/h", "GEM_PATH" => "/a:/b" }
    assert_equal "/h", Gem.dir
    assert_equal ["/a", "/b", "/h"], Gem.path
  end

  def test_gem_is_private
    assert_true Kernel.private_method_defined?(:gem)
    assert_false Kernel.public_method_defined?(:gem)
  end
end
