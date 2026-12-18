# Kernel#require searches $LOAD_PATH for the file. These tests check the
# search itself, so there are no real files: File.file? says yes to every
# path, and __require_load_file (the method __require_file hands the found
# path to) records the path instead of running the file.
class RequireTest < Picotest::Test
  LOAD_PATH = "/picotest/lib"

  # The globals change in place, as code that sets the load path does, so
  # that $: and $" keep naming the same Arrays.
  def setup
    @loaded = []
    @externs = []
    @load_path = $LOAD_PATH.dup
    @loaded_features = $LOADED_FEATURES.dup
    __refill($LOAD_PATH, [LOAD_PATH])
  end

  def teardown
    __refill($LOAD_PATH, @load_path)
    __refill($LOADED_FEATURES, @loaded_features)
  end

  def __refill(ary, items)
    ary.clear
    items.each { |item| ary << item }
  end

  # Replaces Kernel#__require_load_file for the test object, which is the
  # receiver of require. With @nested, the "file" requires that name in
  # turn, and @nested_result has what that require returned; with @broken,
  # it raises.
  def __require_load_file(path, _cwd = false)
    @loaded << path
    if @broken
      @broken = nil
      raise "broken"
    end
    if (nested = @nested)
      @nested = nil
      @nested_result = require(nested)
    end
    true
  end

  # Replaces Kernel#extern for the test object. "eagerlib" stands for a
  # built-in gem initialized at boot (false), "lazylib" and "lazylib/util"
  # for one the build initializes on require, required under either name
  # (mruby's spec.lazy_init: :lazy when asked, the names once told to with
  # force). @externs has the calls as [name, force].
  def extern(name, force = false)
    @externs << [name, force]
    case name
    when "eagerlib" then false
    when "lazylib", "lazylib/util" then force ? ["lazylib", "lazylib/util"] : :lazy
    end
  end

  # The global that PICORB_REQUIRE_LOAD_PATH_FIRST sets
  def __with_load_path_first(on)
    saved = $__require_load_path_first
    $__require_load_path_first = on
    yield
  ensure
    $__require_load_path_first = saved
  end

  # Names a class may define for itself, as Rails' RoutesReloader does
  # load_paths: require and load must not call them.
  def load_paths
    raise "the receiver's own load_paths was called"
  end

  def required?
    raise "the receiver's own required? was called"
  end

  def test_receiver_methods_of_the_same_name_are_not_called
    stub(File).file? { true }
    assert_equal true, require("bar")
    assert_equal ["#{LOAD_PATH}/bar.mrb"], @loaded
  end

  def test_name_without_extension_prefers_mrb
    stub(File).file? { true }
    assert_equal true, require("foo")
    assert_equal ["#{LOAD_PATH}/foo.mrb"], @loaded
  end

  # CRuby accepts "foo.rb" and looks for that file, not for "foo.rb.rb"
  def test_name_with_rb_extension_is_searched_as_is
    stub(File).file? { true }
    assert_equal true, require("foo.rb")
    assert_equal ["#{LOAD_PATH}/foo.rb"], @loaded
  end

  def test_name_with_mrb_extension_is_searched_as_is
    stub(File).file? { true }
    assert_equal true, require("foo.mrb")
    assert_equal ["#{LOAD_PATH}/foo.mrb"], @loaded
  end

  # Another extension is not a source extension: foo.json.mrb, foo.json.rb
  def test_name_with_another_extension_gets_the_source_extensions
    stub(File).file? { true }
    assert_equal true, require("foo.json")
    assert_equal ["#{LOAD_PATH}/foo.json.mrb"], @loaded
  end

  # ./ and ../ are relative to the working directory, not the load path
  def test_dot_slash_name_is_looked_for_in_the_working_directory
    stub(File).file? { true }
    cwd = File.expand_path(".")
    assert_equal true, require("./foo")
    assert_equal ["#{cwd}/foo.mrb"], @loaded
  end

  # load looks in the working directory after the load path; require does not
  def test_load_goes_on_to_the_working_directory
    cwd = File.expand_path(".")
    assert_equal [LOAD_PATH, cwd], __require_load_paths("db/schema.rb", true)
    assert_equal [LOAD_PATH], __require_load_paths("db/schema.rb")
    assert_equal [cwd], __require_load_paths("../x.rb")
    assert_equal [""], __require_load_paths("/x.rb", true)
  end

  def test_loaded_path_is_not_loaded_again
    stub(File).file? { true }
    $LOADED_FEATURES << "#{LOAD_PATH}/foo.rb"
    assert_equal false, require("foo.rb")
    assert_equal [], @loaded
  end

  def test_file_still_loading_is_not_loaded_again
    stub(File).file? { true }
    @nested = "foo.rb"
    assert_equal true, require("foo.rb")
    assert_equal false, @nested_result
    assert_equal ["#{LOAD_PATH}/foo.rb"], @loaded
  end

  def test_file_is_loadable_again_once_its_load_raised
    stub(File).file? { true }
    @broken = true
    assert_raise(RuntimeError) { require("bar.rb") }
    assert_equal true, require("bar.rb")
  end

  # The picotest runner wraps Kernel#require and rescues LoadError from it,
  # so this test calls __require_file, the method that raises.
  def test_missing_file_raises_load_error_with_the_name_as_given
    stub(File).file? { false }
    assert_raise(LoadError, "cannot load such file -- nope.rb") do
      __require_file "nope.rb"
    end
    assert_equal [], @loaded
  end

  def test_short_names_of_the_load_path_and_loaded_features
    $: << "/picotest/other"
    assert_equal [LOAD_PATH, "/picotest/other"], $LOAD_PATH
    $LOADED_FEATURES << "picotest_feature"
    assert_true $".include?("picotest_feature")
  end

  def test_load_error_path_is_the_name_as_given
    return unless RUBY_ENGINE == "mruby" # mruby/c has no LoadError#path
    stub(File).file? { false }
    error = nil
    begin
      __require_file "nope"
    rescue LoadError => e
      error = e
    end
    assert_equal "nope", error&.path
  end

  # The file found on the load path is loaded under its real path, as
  # CRuby's require has it, so that __FILE__ and a caller's path name the
  # same file as __dir__ when the load path runs through a symbolic link,
  # and a feature reached through two links is loaded once
  def test_require_loads_the_real_path
    return unless RUBY_ENGINE == "mruby"
    stub(File).file? { true }
    stub(File).realpath { "/real/lib/foo.mrb" }
    assert_equal true, require("foo")
    assert_equal ["/real/lib/foo.mrb"], @loaded
    $LOADED_FEATURES << "/real/lib/foo.mrb"
    assert_equal false, require("other_link_to_foo")
    assert_equal ["/real/lib/foo.mrb"], @loaded
  end

  # The File of picoruby-vfs has no realpath (and no links): the path as found
  def test_require_without_file_realpath_loads_the_path_as_found
    return unless RUBY_ENGINE == "mruby"
    # realpath goes before the stub: a stubbed File has another singleton class
    sc = File.singleton_class
    sc.send(:alias_method, :__realpath_saved, :realpath)
    sc.send(:remove_method, :realpath)
    begin
      stub(File).file? { true }
      assert_equal true, require("foo")
      assert_equal ["#{LOAD_PATH}/foo.mrb"], @loaded
    ensure
      sc.send(:alias_method, :realpath, :__realpath_saved)
      sc.send(:remove_method, :__realpath_saved)
    end
  end

  # __dir__ and require_relative read the caller's file from the debug
  # info of its code, which mruby/c does not have.

  # The real path, as CRuby's: /tmp is a link to /private/tmp on macOS
  def test_dir_is_the_real_directory_of_the_caller_s_file
    return unless RUBY_ENGINE == "mruby"
    stub(File).exist? { true }
    assert_equal File.dirname(File.realpath(__FILE__)), __dir__
  end

  def test_require_relative_looks_beside_the_caller_s_file
    return unless RUBY_ENGINE == "mruby"
    stub(File).file? { true }
    stub(File).exist? { true }
    dir = File.dirname(File.realpath(__FILE__))
    assert_equal true, require_relative("foo")
    assert_equal true, require_relative("../bar.rb")
    # expand_path, not "#{File.dirname(dir)}/bar.rb": that is "//bar.rb"
    # when the file is in /tmp
    assert_equal ["#{dir}/foo.mrb", File.expand_path("../bar.rb", dir)], @loaded
  end

  # The File of picoruby-vfs has no realpath: the name as given
  def test_dir_without_file_realpath
    return unless RUBY_ENGINE == "mruby"
    sc = File.singleton_class
    sc.send(:alias_method, :__realpath_saved, :realpath)
    sc.send(:remove_method, :realpath)
    begin
      assert_equal File.dirname(__FILE__), __dir__
    ensure
      sc.send(:alias_method, :realpath, :__realpath_saved)
      sc.send(:remove_method, :__realpath_saved)
    end
  end

  # An eval given no file has no directory; given one that does not exist,
  # its directory is that name's
  def test_dir_and_require_relative_in_eval
    return unless RUBY_ENGINE == "mruby"
    assert_nil eval("__dir__")
    assert_equal "lib/sub", eval("__dir__", nil, "lib/sub/x.rb")
    assert_raise(LoadError, "cannot infer basepath") do
      eval("require_relative 'foo'")
    end
  end

  # PICORB_REQUIRE_LOAD_PATH_FIRST (default.rb): a file on the load path
  # wins over a built-in gem that the build initializes on require, which
  # is asked about but not initialized
  def test_load_path_first_loads_the_file_over_a_lazy_built_in
    stub(File).file? { true }
    __with_load_path_first(true) { assert_equal true, require("lazylib") }
    assert_equal ["#{LOAD_PATH}/lazylib.mrb"], @loaded
    assert_equal [["lazylib", false]], @externs
  end

  def test_load_path_first_initializes_the_lazy_built_in_without_a_file
    stub(File).file? { false }
    __with_load_path_first(true) do
      assert_equal true, require("lazylib")
      assert_equal false, require("lazylib")
    end
    assert_equal [], @loaded
    assert_equal [["lazylib", false], ["lazylib", true]], @externs
    assert_true $LOADED_FEATURES.include?("lazylib")
  end

  # Once initialized, the built-in is a loaded feature under each of its
  # names: a file of its other name would reopen what it defined
  def test_initialized_lazy_built_in_is_loaded_under_its_other_names
    stub(File).file? { false }
    __with_load_path_first(true) { assert_equal true, require("lazylib") }
    stub(File).file? { true }
    __with_load_path_first(true) { assert_equal false, require("lazylib/util") }
    assert_equal [], @loaded
    assert_equal [["lazylib", false], ["lazylib", true]], @externs
    assert_true $LOADED_FEATURES.include?("lazylib/util")
  end

  # A built-in gem initialized at boot is taken whatever the load path has:
  # a file of its name would reopen what it defined
  def test_load_path_first_leaves_a_built_in_initialized_at_boot_alone
    stub(File).file? { true }
    __with_load_path_first(true) { assert_equal false, require("eagerlib") }
    assert_equal [], @loaded
    assert_equal [["eagerlib", false]], @externs
    assert_true $LOADED_FEATURES.include?("eagerlib")
  end

  # Without it (device builds), the built-in comes first, as before
  def test_built_in_comes_first_without_load_path_first
    stub(File).file? { true }
    __with_load_path_first(nil) { assert_equal true, require("lazylib") }
    assert_equal [], @loaded
    assert_equal [["lazylib", false], ["lazylib", true]], @externs
  end

  # The real thing where the build has it (default.rb, test:gems:host):
  # picoruby-logger is not initialized until required. On another receiver
  # than the test object, whose extern is the stand-in above.
  def test_lazy_built_in_gem_is_initialized_by_require
    return unless RUBY_ENGINE == "mruby" && $__require_load_path_first
    assert_equal false, Object.const_defined?(:Logger)
    assert_equal true, Object.new.instance_eval { require "logger" }
    assert_equal true, Object.const_defined?(:Logger)
    assert_equal false, Object.new.instance_eval { require "logger" }
  end

  # The real thing again: picoruby-net-http is initialized on require and
  # depends on picoruby-uri, initialized on require too. mruby initializes
  # the named gem alone, so require takes the dependency first, through the
  # same steps as any require: here a uri.rb on the load path stands in for
  # it, and the built-in uri is left as it is. One test, since neither gem
  # can be uninitialized for a second one. The file is written to the host
  # filesystem, which the File of picoruby-vfs does not see.
  def test_lazy_dependency_of_a_lazy_built_in_gem_goes_through_require
    return unless RUBY_ENGINE == "mruby" && $__require_load_path_first
    return unless Object.new.instance_eval { extern("net/http") } == :lazy
    return if Object.const_defined?(:VFS)
    assert_equal false, Object.const_defined?(:URI)
    dir = "/tmp/picoruby_require_test_#{Time.now.to_i}_#{object_id}"
    Dir.mkdir(dir)
    uri_rb = "#{dir}/uri.rb"
    File.open(uri_rb, "w") { |f| f.write "module URI\n  FROM_FILE = true\nend\n" }
    real_uri_rb = File.realpath(uri_rb)
    $LOAD_PATH << dir
    begin
      assert_equal true, Object.new.instance_eval { require "net/http" }
    ensure
      File.unlink(uri_rb)
      Dir.rmdir(dir)
      $LOAD_PATH.delete(dir)
    end
    assert_equal true, URI.const_defined?(:FROM_FILE)
    assert_equal false, URI.respond_to?(:parse)
    assert_equal true, Net.const_defined?(:HTTP)
    assert_true $LOADED_FEATURES.include?(real_uri_rb)
    assert_true $LOADED_FEATURES.include?("net/http")
    assert_false $LOADED_FEATURES.include?("uri")
  end

  # A lazy built-in gem whose init raised counts as initialized for mruby and
  # is never initialized again in that process, so a retried require of it
  # cannot report success: it raises LoadError. Here the init raises through
  # the file net-http requires for uri. In a process of its own (run_script,
  # the test binary with -e): the test above takes this process's one
  # initialization of net-http. No single quotes in the script: -e '...'.
  def test_lazy_built_in_gem_whose_init_raised_fails_again
    return unless RUBY_ENGINE == "mruby" && $__require_load_path_first
    return unless Object.new.instance_eval { extern("net/http") } == :lazy
    return if Object.const_defined?(:VFS)
    script = %q(d = "/tmp/picoruby_require_test_raise_" + Time.now.to_i.to_s; Dir.mkdir(d); f = File.open(d + "/uri.rb", "w"); f.write("raise %(boom)\n"); f.close; $LOAD_PATH << d; begin; require "net/http"; puts "first: no raise"; rescue Exception => e; puts "first: " + e.class.to_s; end; File.unlink(d + "/uri.rb"); Dir.rmdir(d); begin; r = require "net/http"; puts "second: " + r.inspect + " Net=" + Object.const_defined?(:Net).to_s; rescue LoadError => e; puts "second: LoadError " + e.path.to_s; end; puts "loaded: " + $LOADED_FEATURES.include?("net/http").to_s)
    lines = run_script(script).split("\n")
    assert_equal "first: RuntimeError", lines[0]
    assert_equal "second: LoadError net/http", lines[1]
    assert_equal "loaded: false", lines[2]
  end

  # The init that raised may be a dependency's, inside the gem's own init:
  # here the built-in uri's, since URI is a class already when net-http
  # requires it. Both are remembered: a later require of either raises.
  def test_failed_lazy_init_inside_a_lazy_init_is_remembered_too
    return unless RUBY_ENGINE == "mruby" && $__require_load_path_first
    return unless Object.new.instance_eval { extern("net/http") } == :lazy
    return if Object.const_defined?(:VFS)
    script = %q(class URI; end; begin; require "net/http"; puts "first: no raise"; rescue Exception => e; puts "first: " + e.class.to_s; end; begin; r = require "uri"; puts "uri: " + r.inspect; rescue LoadError => e; puts "uri: LoadError"; end; begin; r = require "net/http"; puts "http: " + r.inspect; rescue LoadError => e; puts "http: LoadError"; end; puts "loaded: " + ($LOADED_FEATURES.include?("uri") || $LOADED_FEATURES.include?("net/http")).to_s)
    lines = run_script(script).split("\n")
    assert_equal "first: TypeError", lines[0]
    assert_equal "uri: LoadError", lines[1]
    assert_equal "http: LoadError", lines[2]
    assert_equal "loaded: false", lines[3]
  end

  # A file the init requires may require the gem back (circular): mruby
  # finds the gem recorded and that require lists it as loaded. When the
  # init then raises, the gem is unlisted along with being remembered, so
  # that the retry raises rather than answer false for a gem already loaded.
  def test_lazy_built_in_gem_required_back_from_its_failed_init_is_not_loaded
    return unless RUBY_ENGINE == "mruby" && $__require_load_path_first
    return unless Object.new.instance_eval { extern("net/http") } == :lazy
    return if Object.const_defined?(:VFS)
    script = %q(d = "/tmp/picoruby_require_test_circular_" + Time.now.to_i.to_s; Dir.mkdir(d); f = File.open(d + "/uri.rb", "w"); f.write("require %(net/http)\nraise %(boom)\n"); f.close; $LOAD_PATH << d; begin; require "net/http"; puts "first: no raise"; rescue Exception => e; puts "first: " + e.class.to_s; end; File.unlink(d + "/uri.rb"); Dir.rmdir(d); begin; r = require "net/http"; puts "second: " + r.inspect; rescue LoadError => e; puts "second: LoadError"; end; puts "loaded: " + $LOADED_FEATURES.include?("net/http").to_s)
    lines = run_script(script).split("\n")
    assert_equal "first: RuntimeError", lines[0]
    assert_equal "second: LoadError", lines[1]
    assert_equal "loaded: false", lines[2]
  end
end
