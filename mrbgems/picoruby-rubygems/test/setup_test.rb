class SetupTest < Picotest::Test
  def setup
    skip("picoruby-vfs is in this build") if Object.const_defined?(:VFS)
    @root = "/tmp/picoruby-rubygems-test-#{(Time.now.to_f * 1000).to_i}"   # the test build has no Process
    @home = "#{@root}/gemhome"
    mk "#{@home}/gems/racc-1.8.1/lib"
    mk "#{@home}/gems/concurrent-ruby-1.3.8/lib/concurrent-ruby"
    mk "#{@home}/specifications"
    File.write("#{@home}/specifications/racc-1.8.1.gemspec", "Gem::Specification.new do |s|\n  s.name = \"racc\".freeze\n  s.require_paths = [\"lib\".freeze]\nend\n")
    File.write("#{@home}/specifications/concurrent-ruby-1.3.8.gemspec", "Gem::Specification.new do |s|\n  s.require_paths = [\"lib/concurrent-ruby\".freeze]\nend\n")
    mk "#{@root}/app"
    mk "#{@root}/local/mygem/lib"
    File.write("#{@root}/local/mygem/mygem.gemspec", "Gem::Specification.new do |s|\n  s.name = \"mygem\"\n  s.require_path = \"lib\"\nend\n")
    File.write("#{@root}/app/Gemfile.lock", <<~LOCK)
      PATH
        remote: ../local
        specs:
          mygem (0.1.0)

      GEM
        remote: https://rubygems.org/
        specs:
          concurrent-ruby (1.3.8)
          racc (1.8.1)

      DEPENDENCIES
        mygem!
        racc
    LOCK
    @before = $LOAD_PATH.dup
    Gem::Specification.reset
    Gem.__reset_setup
  end

  def teardown
    $LOAD_PATH.replace(@before) if @before
    Gem::Specification.reset
    Gem.__reset_setup
    ENV.delete("BUNDLE_GEMFILE")
    rm_tree(@root) if @root
  end

  def mk(dir)
    path = ""
    dir.split("/").each do |p|
      next if p.empty?
      path += "/#{p}"
      Dir.mkdir(path) unless Dir.exist?(path)
    end
  end

  def rm_tree(dir)
    return unless Dir.exist?(dir)
    Dir.glob("#{dir}/**/*").sort.reverse.each do |f|
      File.directory?(f) ? Dir.rmdir(f) : File.unlink(f)
    end
    Dir.rmdir(dir)
  end

  def test_setup_puts_the_lock_on_the_load_path
    Gem.setup("#{@root}/app/Gemfile.lock", [@home])
    assert_equal ["#{@root}/local/mygem/lib", "#{@home}/gems/concurrent-ruby-1.3.8/lib/concurrent-ruby", "#{@home}/gems/racc-1.8.1/lib"], $LOAD_PATH[0, 3]
    assert_equal ["mygem", "concurrent-ruby", "racc"], Gem.loaded_specs.keys
    assert_equal ["lib/concurrent-ruby"], Gem.loaded_specs["concurrent-ruby"].require_paths
    assert_equal "#{@home}/gems/racc-1.8.1", Gem.loaded_specs["racc"].gem_dir
    assert_equal :path, Gem.loaded_specs["mygem"].source
    assert_equal Gem::Version.new("0.1.0"), Gem.loaded_specs["mygem"].version
    assert_true gem("racc", "~> 1.8")
    size = $LOAD_PATH.size
    Gem.setup("#{@root}/app/Gemfile.lock", [@home])
    assert_equal size, $LOAD_PATH.size
  end

  def test_missing_gem_raises_or_skips
    File.write("#{@root}/app/Gemfile.lock", "GEM\n  remote: https://rubygems.org/\n  specs:\n    nothere (1.0)\n    racc (1.8.1)\n\nDEPENDENCIES\n  nothere\n  racc\n")
    assert_raise(Gem::MissingSpecError) { Gem.setup("#{@root}/app/Gemfile.lock", [@home]) }
    Gem.__reset_setup
    Gem::Specification.reset
    Gem.setup("#{@root}/app/Gemfile.lock", [@home], strict: false)
    assert_equal ["nothere-1.0"], Gem.skipped_specs
    assert_equal ["racc"], Gem.loaded_specs.keys
  end

  # The lock lists every platform's line of a gem, so also what only another
  # platform's line depends on: nokogiri's source gem needs mini_portile2,
  # which Bundler does not install beside the precompiled one
  def test_gem_that_only_an_unused_variant_needs_may_be_missing
    local = RUBY_PLATFORM.downcase
    mk "#{@home}/gems/nokogiri-1.16.7-#{local}/lib"
    lock = "GEM\n  remote: https://rubygems.org/\n  specs:\n    mini_portile2 (2.8.9)\n    nokogiri (1.16.7)\n      mini_portile2 (~> 2.8.2)\n      racc (~> 1.4)\n    nokogiri (1.16.7-#{local})\n      racc (~> 1.4)\n    racc (1.8.1)\n\nDEPENDENCIES\n  nokogiri\n"
    File.write("#{@root}/app/Gemfile.lock", lock)
    Gem.setup("#{@root}/app/Gemfile.lock", [@home])
    assert_equal ["nokogiri", "racc"], Gem.loaded_specs.keys
    assert_equal ["mini_portile2-2.8.9"], Gem.skipped_specs
  end

  # the same lock where the source gem is the one installed
  def test_gem_that_the_installed_variant_needs_must_be_there
    mk "#{@home}/gems/nokogiri-1.16.7/lib"
    lock = "GEM\n  remote: https://rubygems.org/\n  specs:\n    mini_portile2 (2.8.9)\n    nokogiri (1.16.7)\n      mini_portile2 (~> 2.8.2)\n    nokogiri (1.16.7-java)\n\nDEPENDENCIES\n  nokogiri\n"
    File.write("#{@root}/app/Gemfile.lock", lock)
    e = nil
    begin
      Gem.setup("#{@root}/app/Gemfile.lock", [@home])
    rescue Gem::MissingSpecError => e
    end
    assert_equal "mini_portile2", e&.name
  end

  def test_find_lockfile
    assert_equal "#{@root}/app/Gemfile.lock", Gem.find_lockfile("#{@root}/app")
    mk "#{@root}/app/sub/dir"
    assert_equal "#{@root}/app/Gemfile.lock", Gem.find_lockfile("#{@root}/app/sub/dir")
    assert_nil Gem.find_lockfile("#{@root}/local")
    ENV["BUNDLE_GEMFILE"] = "#{@root}/app/Gemfile"
    assert_equal "#{@root}/app/Gemfile.lock", Gem.find_lockfile("/")
  end

  # mruby takes at most 32 splatted arguments: a lock of 70 gems must still
  # go on the load path whole and in order
  def test_many_gems_prepend_in_order
    lines = ["GEM", "  remote: https://rubygems.org/", "  specs:"]
    i = 0
    while i < 40
      mk "#{@home}/gems/many#{i}-1.0/lib"
      lines << "    many#{i} (1.0)"
      i += 1
    end
    lines << "" << "DEPENDENCIES" << "  many0" << ""
    File.write("#{@root}/app/Gemfile.lock", lines.join("\n"))
    Gem.setup("#{@root}/app/Gemfile.lock", [@home])
    assert_equal 40, Gem.loaded_specs.size
    assert_equal "#{@home}/gems/many0-1.0/lib", $LOAD_PATH[0]
    assert_equal "#{@home}/gems/many39-1.0/lib", $LOAD_PATH[39]
    assert_equal @before.size + 40, $LOAD_PATH.size
  end

  # Of a gem's platform lines, the installed one is taken: this platform's
  # first, then "ruby", then whichever directory exists
  def test_platform_variant_that_is_installed_is_chosen
    local = RUBY_PLATFORM.downcase
    mk "#{@home}/gems/nokogiri-1.16.7-#{local}/lib"
    mk "#{@home}/gems/racc-1.6.0/lib"
    File.write("#{@root}/app/Gemfile.lock", "GEM\n  remote: https://rubygems.org/\n  specs:\n    nokogiri (1.16.7-x86_64-linux)\n    nokogiri (1.16.7-#{local})\n    nokogiri (1.16.7-java)\n    racc (1.6.0)\n    racc (1.6.0-java)\n\nDEPENDENCIES\n  nokogiri\n  racc\n")
    Gem.setup("#{@root}/app/Gemfile.lock", [@home])
    assert_equal ["nokogiri", "racc"], Gem.loaded_specs.keys
    assert_equal local, Gem.loaded_specs["nokogiri"].platform
    assert_equal "#{@home}/gems/nokogiri-1.16.7-#{local}", Gem.loaded_specs["nokogiri"].gem_dir
    assert_equal "ruby", Gem.loaded_specs["racc"].platform
    assert_equal ["#{@home}/gems/nokogiri-1.16.7-#{local}/lib", "#{@home}/gems/racc-1.6.0/lib"], $LOAD_PATH[0, 2]
  end

  # A platform line that RUBY_PLATFORM does not begin with, but that runs
  # here by Gem::Platform#===, still comes before "ruby": Bundler writes
  # "x86_64-linux-gnu" where PicoRuby's RUBY_PLATFORM is "x86_64-Linux"
  def test_platform_variant_matched_by_platform_rules
    local = Gem::Platform.local
    platform = "#{local.cpu}-#{local.os}-#{"linux" == local.os ? "gnu" : "24"}"
    mk "#{@home}/gems/sass-embedded-1.80.0/lib"
    mk "#{@home}/gems/sass-embedded-1.80.0-#{platform}/lib"
    File.write("#{@root}/app/Gemfile.lock", "GEM\n  remote: https://rubygems.org/\n  specs:\n    sass-embedded (1.80.0)\n    sass-embedded (1.80.0-#{platform})\n\nDEPENDENCIES\n  sass-embedded\n")
    Gem.setup("#{@root}/app/Gemfile.lock", [@home])
    assert_equal platform, Gem.loaded_specs["sass-embedded"].platform
    assert_equal "#{@home}/gems/sass-embedded-1.80.0-#{platform}/lib", $LOAD_PATH[0]
  end

  # A default gem, as CRuby installs one: an empty gems/<name>-<version>,
  # the gemspec under specifications/default/, the files in rubylibdir
  # (lib/ruby/<version> beside lib/ruby/gems/<version>), which goes after
  # the installed gems so that a newer one installed there comes first
  def test_default_gem_from_rubylibdir
    home = "#{@root}/ruby/lib/ruby/gems/4.1.0"
    rubylib = "#{@root}/ruby/lib/ruby/4.1.0"
    mk "#{home}/gems/fileutils-1.8.1"
    mk "#{home}/gems/racc-1.8.1/lib"
    mk "#{home}/specifications/default"
    mk rubylib
    File.write("#{rubylib}/fileutils.rb", "")
    File.write("#{home}/specifications/default/fileutils-1.8.1.gemspec", "Gem::Specification.new do |s|\n  s.require_paths = [\"lib\".freeze]\nend\n")
    File.write("#{@root}/app/Gemfile.lock", "GEM\n  remote: https://rubygems.org/\n  specs:\n    fileutils (1.8.1)\n    racc (1.8.1)\n\nDEPENDENCIES\n  fileutils\n  racc\n")
    Gem.setup("#{@root}/app/Gemfile.lock", [home])
    assert_equal ["#{home}/gems/racc-1.8.1/lib", rubylib], $LOAD_PATH[0, 2]
    assert_equal rubylib, Gem.loaded_specs["fileutils"].gem_dir
    assert_true Gem.loaded_specs["fileutils"].default_gem?
    assert_false Gem.loaded_specs["racc"].default_gem?
  end

  # a gem with no lib of its own (rails, a meta gem) is still activated,
  # as Bundler activates it, and adds nothing to the load path
  def test_gem_without_a_lib_is_activated
    mk "#{@home}/gems/meta-1.0"
    File.write("#{@root}/app/Gemfile.lock", "GEM\n  remote: https://rubygems.org/\n  specs:\n    meta (1.0)\n\nDEPENDENCIES\n  meta\n")
    size = $LOAD_PATH.size
    Gem.setup("#{@root}/app/Gemfile.lock", [@home])
    assert_equal size, $LOAD_PATH.size
    assert_true gem("meta")
  end

  # bundle config set --local path: the app's .bundle/config, relative to
  # the app; BUNDLE_PATH in the environment comes after it, as Bundler has it
  def test_bundle_path_from_the_app_config
    mk "#{@root}/app/.bundle"
    mk "#{@root}/app/vendor/bundle/ruby/4.1.0"
    File.write("#{@root}/app/.bundle/config", "---\nBUNDLE_PATH: \"vendor/bundle\"\n")
    ENV["BUNDLE_GEMFILE"] = "#{@root}/app/Gemfile"
    ENV["BUNDLE_PATH"] = "/elsewhere"
    Gem.clear_paths
    assert_equal ["#{@root}/app/vendor/bundle/ruby/4.1.0"], Gem.path
  ensure
    ENV.delete("BUNDLE_PATH")
    Gem.clear_paths
    # rm_tree's glob passes over dot entries
    File.unlink("#{@root}/app/.bundle/config") if File.exist?("#{@root}/app/.bundle/config")
    Dir.rmdir("#{@root}/app/.bundle") if Dir.exist?("#{@root}/app/.bundle")
  end

  def test_setup_with_a_lockfile_object_and_no_lock
    lock = Gem::Lockfile.load("#{@root}/app/Gemfile.lock")
    Gem.setup(lock, [@home])
    assert_equal "#{@root}/app/Gemfile.lock", Gem.loaded_specs["racc"].loaded_from
    Gem.__reset_setup
    assert_raise(ArgumentError) { Gem.setup(nil, [@home]) }
  end
end
