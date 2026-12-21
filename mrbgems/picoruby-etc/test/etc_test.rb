# The expectations follow CRuby's etc: the same method names, the same
# Struct shapes for Passwd and Group, the same ArgumentError messages.
# Accounts that every POSIX system has (uid 0, gid 0) stand in for a known
# user and group.
class EtcTest < Picotest::Test
  def test_require_answers_false
    # built into the binary, as a second require of CRuby's etc
    assert_false(require "etc")
  end

  def test_nprocessors_is_a_positive_integer
    n = Etc.nprocessors
    assert_true(n.is_a?(Integer))
    assert_true(1 <= n)
  end

  def test_getlogin_is_a_string_or_nil
    login = Etc.getlogin
    if ENV["USER"]
      assert_true(login.is_a?(String))
      assert_true(0 < login.size)
    else
      assert_true(login.nil? || login.is_a?(String))
    end
  end

  def test_uname_has_the_five_fields
    u = Etc.uname
    assert_true(u.is_a?(Hash))
    assert_equal([:sysname, :nodename, :release, :version, :machine], u.keys)
    assert_true(u[:sysname].is_a?(String))
    assert_true(0 < u[:machine].size)
  end

  def test_passwd_and_group_members
    assert_equal([:name, :passwd, :uid, :gid, :gecos, :dir, :shell], Etc::Passwd.members)
    assert_equal([:name, :passwd, :gid, :mem], Etc::Group.members)
    assert_true(Etc::Passwd.ancestors.include?(Struct))
    assert_true(Etc::Group.ancestors.include?(Struct))
  end

  def test_getpwuid_zero_is_root
    pw = Etc.getpwuid(0)
    assert_true(pw.is_a?(Etc::Passwd))
    assert_equal("root", pw.name)
    assert_equal(0, pw.uid)
    assert_true(pw.gid.is_a?(Integer))
    assert_true(pw.dir.is_a?(String))
    assert_true(pw.shell.is_a?(String))
    assert_true(pw.passwd.is_a?(String))
    assert_true(pw.gecos.is_a?(String))
  end

  def test_getpwuid_defaults_to_the_current_user
    pw = Etc.getpwuid
    assert_true(pw.uid.is_a?(Integer))
    assert_equal(pw.uid, Etc.getpwnam(pw.name).uid)
  end

  def test_getpwnam_roundtrip
    pw = Etc.getpwnam("root")
    assert_equal(0, pw.uid)
    assert_equal("root", pw.name)
  end

  def test_getpwnam_unknown_raises
    assert_raise(ArgumentError, "can't find user for no-such-user-picoruby") { Etc.getpwnam("no-such-user-picoruby") }
  end

  def test_getpwuid_unknown_raises
    assert_raise(ArgumentError, "can't find user for 2147483647") { Etc.getpwuid(2147483647) }
  end

  def test_getgrgid_zero
    gr = Etc.getgrgid(0)
    assert_true(gr.is_a?(Etc::Group))
    assert_equal(0, gr.gid)
    assert_true(["root", "wheel"].include?(gr.name))
    assert_true(gr.passwd.is_a?(String))
    assert_true(gr.mem.is_a?(Array))
  end

  def test_getgrgid_defaults_to_the_current_group
    gr = Etc.getgrgid
    assert_true(gr.gid.is_a?(Integer))
    assert_equal(gr.gid, Etc.getgrnam(gr.name).gid)
  end

  def test_getgrnam_roundtrip
    name = Etc.getgrgid(0).name
    assert_equal(0, Etc.getgrnam(name).gid)
  end

  def test_getgrnam_unknown_raises
    assert_raise(ArgumentError, "can't find group for no-such-group-picoruby") { Etc.getgrnam("no-such-group-picoruby") }
  end
end
