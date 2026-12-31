# The expectations follow CRuby's rbconfig: every value a String, and
# bindir + ruby_install_name + EXEEXT naming the running interpreter.
class RbConfigTest < Picotest::Test
  def test_require_answers_false
    # built into the binary, as a second require of CRuby's preloaded rbconfig
    assert_false(require "rbconfig")
  end

  def test_ruby_names_the_running_binary
    ruby = RbConfig.ruby
    assert_true(ruby.is_a?(String))
    assert_equal(File.basename(ENV["PICORB_TEST_TARGET_VM"]), File.basename(ruby))
    # picoruby-vfs, when the build has it, answers for a filesystem of its
    # own, where the host's files are not
    assert_equal([ruby, true], [ruby, File.exist?(ruby)]) unless Object.const_defined?(:VFS)
  end

  def test_every_value_is_a_string
    config = RbConfig::CONFIG
    assert_true(config.is_a?(Hash))
    assert_true(config.size > 10)
    keys = config.keys
    i = 0
    while i < keys.size
      assert_true(keys[i].is_a?(String))
      assert_true(config[keys[i]].is_a?(String))
      i += 1
    end
  end

  def test_bindir_and_install_name_rebuild_ruby
    config = RbConfig::CONFIG
    assert_equal(RbConfig.ruby, config["bindir"] + "/" + config["ruby_install_name"] + config["EXEEXT"])
    assert_equal(config["ruby_install_name"], config["RUBY_INSTALL_NAME"])
  end

  def test_platform_halves
    config = RbConfig::CONFIG
    cpu, os = MRUBY_PLATFORM.split("-", 2)
    if os == "darwin"
      # with the major version of the kernel, as CRuby's
      assert_equal("darwin" + `uname -r`.split(".")[0], config["host_os"])
    else
      assert_equal(os, config["host_os"])
    end
    assert_equal(config["host_os"], config["target_os"])
    assert_equal(cpu, config["host_cpu"])
    assert_equal(cpu, config["target_cpu"])
    assert_equal(MRUBY_PLATFORM, config["arch"])
    assert_equal(MRUBY_PLATFORM, config["host"])
    assert_equal(MRUBY_PLATFORM, config["target"])
    assert_equal(MRUBY_PLATFORM, config["platform"])
    # CRuby's patterns match the lower case spelling
    assert_equal(config["host_os"].downcase, config["host_os"])
  end

  def test_version_parts
    config = RbConfig::CONFIG
    assert_equal(RUBY_VERSION, config["ruby_version"])
    assert_equal(RUBY_VERSION, config["RUBY_PROGRAM_VERSION"])
    assert_equal(RUBY_VERSION.split(".")[0], config["MAJOR"])
    assert_equal(RUBY_VERSION.split(".")[1], config["MINOR"])
    assert_equal(RUBY_VERSION.split(".")[2] || "0", config["TEENY"])
  end

  def test_posix_extensions
    config = RbConfig::CONFIG
    assert_equal("", config["EXEEXT"])
    assert_true(["so", "bundle"].include?(config["DLEXT"]))
    assert_true(["yes", "no"].include?(config["GCC"]))
  end

  def test_directories_hang_off_prefix
    config = RbConfig::CONFIG
    prefix = config["prefix"]
    assert_equal(File.dirname(config["bindir"]), prefix)
    assert_equal(prefix, config["exec_prefix"])
    assert_equal(prefix + "/lib", config["libdir"])
    assert_equal(config["libdir"] + "/picoruby", config["rubylibdir"])
    assert_equal(config["rubylibdir"] + "/site_ruby", config["sitelibdir"])
    assert_equal(prefix + "/share", config["datadir"])
  end

  def test_config_is_mutable
    RbConfig::CONFIG["picoruby_rbconfig_test"] = "x"
    assert_equal("x", RbConfig::CONFIG["picoruby_rbconfig_test"])
    RbConfig::CONFIG.delete("picoruby_rbconfig_test")
    assert_nil(RbConfig::CONFIG["picoruby_rbconfig_test"])
  end
end
