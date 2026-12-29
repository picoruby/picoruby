# The expected values are CRuby's (pathname 0.4.0)
class PathnameTest < Picotest::Test
  def test_comparison
    assert_equal(0, Pathname.new("a") <=> Pathname.new("a"))
    assert_equal(1, Pathname.new("b") <=> Pathname.new("a"))
    assert_equal(-1, Pathname.new("a") <=> Pathname.new("b"))
    # "/" sorts before every other byte
    ss = %w[a a/ a/b a. a0]
    i = 0
    while i < ss.size - 1
      assert_equal(-1, Pathname.new(ss[i]) <=> Pathname.new(ss[i + 1]))
      i += 1
    end
    assert_equal(nil, Pathname.new("a") <=> "a")
  end

  def test_join
    assert_equal(Pathname("a/b/c"), Pathname("a").join(Pathname("b"), Pathname("c")))
    assert_equal(Pathname("/a/b/c"), Pathname("/a").join(Pathname("b"), Pathname("c")))
    assert_equal(Pathname("/b/c"), Pathname("/a").join(Pathname("/b"), Pathname("c")))
    assert_equal(Pathname("/c"), Pathname("/a").join(Pathname("/b"), Pathname("/c")))
    assert_equal(Pathname("/c"), Pathname("/a").join("/b", "/c"))
    assert_equal(Pathname("/foo/var"), Pathname("/foo/var").join)
  end

  def test_plus_and_slash
    assert_equal(Pathname, (Pathname("a") + Pathname("b")).class)
    assert_equal("a/b", (Pathname("a") / "b").to_s)
    assert_equal("/usr/lib", (Pathname("/usr/bin") + "../lib").to_s)
  end

  def test_each_filename
    result = []
    assert_nil(Pathname.new("/usr/bin/ruby").each_filename { |f| result << f })
    assert_equal(%w[usr bin ruby], result)
    assert_equal(%w[usr bin ruby], Pathname.new("/usr/bin/ruby").each_filename.to_a)
  end

  def test_ascend_and_descend_with_a_block
    result = []
    Pathname.new("/a/b/c").ascend { |v| result << v.to_s }
    assert_equal(["/a/b/c", "/a/b", "/a", "/"], result)
    result = []
    Pathname.new("a/b/c").descend { |v| result << v.to_s }
    assert_equal(["a", "a/b", "a/b/c"], result)
  end

  def test_kernel_pathname
    pn = Pathname.new("a")
    assert_equal(pn, Pathname("a"))
    assert_true(pn.equal?(Pathname(pn)))
    assert_equal(pn, Kernel.Pathname("a"))
  end

  def test_initialize
    p1 = Pathname.new("a")
    assert_equal("a", p1.to_s)
    assert_equal(p1, Pathname.new(p1))
    assert_raise(TypeError) { Pathname.new(Object.new) }
    assert_raise(TypeError) { Pathname.new(nil) }
    obj = Object.new
    def obj.to_path; "a/path"; end
    assert_equal("a/path", Pathname.new(obj).to_s)
    obj = Object.new
    def obj.to_str; "a/b"; end
    assert_equal("a/b", Pathname.new(obj).to_s)
    assert_raise(ArgumentError) { Pathname.new("a\0") }
  end

  def test_equality
    obj = Pathname.new("a")
    assert_equal(false, obj == "a")
    assert_equal(false, "a" == obj)
    assert_equal(false, obj == :a)
    obj2 = Pathname.new("a")
    assert_equal(true, obj == obj2)
    assert_equal(true, obj === obj2)
    assert_equal(true, obj.eql?(obj2))
    h = {}
    h[Pathname.new("a")] = 1
    h[Pathname.new("a")] = 2
    assert_equal(1, h.size)
  end

  def test_freeze
    obj = Pathname.new("a")
    assert_true(obj.equal?(obj.freeze))
    assert_equal(false, Pathname.new("a").frozen?)
    assert_equal(true, Pathname.new("a").freeze.frozen?)
    assert_equal(false, Pathname.new("a").freeze.to_s.frozen?)
  end

  def test_to_s_and_inspect
    str = "a"
    obj = Pathname.new(str)
    assert_equal(str, obj.to_s)
    assert_false(str.equal?(obj.to_s))
    assert_false(obj.to_s.equal?(obj.to_s))
    assert_equal("a", obj.to_path)
    assert_equal("#<Pathname:a>", obj.inspect)
  end

  def test_sub_ext_edges
    assert_equal(".txt", Pathname.new("").sub_ext(".txt").to_s)
    assert_equal("/.txt", Pathname.new("/").sub_ext(".txt").to_s)
    assert_equal(".bashrc.rb", Pathname.new(".bashrc").sub_ext(".rb").to_s)
    assert_equal("foo.rb", Pathname.new("foo.").sub_ext(".rb").to_s)
    assert_equal("foo.c", Pathname.new("foo.rb/").sub_ext(".c").to_s)
    assert_equal("..x.c", Pathname.new("..x.y").sub_ext(".c").to_s)
    assert_equal("dir.x/file.c", Pathname.new("dir.x/file").sub_ext(".c").to_s)
  end

  def test_sub_with_a_block
    assert_equal("a.O", Pathname.new("a.o").sub(/o\z/) { |m| m.upcase }.to_s)
  end

  def test_names
    pn = Pathname.new("/usr/lib/libc.so.6")
    assert_equal(Pathname("libc.so.6"), pn.basename)
    assert_equal(Pathname("libc.so"), pn.basename(".6"))
    assert_equal(Pathname("/usr/lib"), pn.dirname)
    assert_equal(".6", pn.extname)
    assert_equal([Pathname("/usr/lib"), Pathname("libc.so.6")], pn.split)
    assert_equal(Pathname("/x/y"), Pathname("y").expand_path("/x"))
  end

  def tmpdir
    @tmpdir ||= "#{ENV['TMPDIR'] || '/tmp'}/picoruby_pathname_test_#{rand(1_000_000)}"
  end

  # Where picoruby-vfs is built in, its Dir and File stand for mruby-dir's
  # and mruby-io's only in part, so the tests of the file system go on the
  # builds without it
  def make_tmpdir
    skip("picoruby-vfs is in this build") if Object.const_defined?(:VFS)
    Dir.mkdir(tmpdir)
  end

  def teardown
    remove_tree(@tmpdir) if @tmpdir && !Object.const_defined?(:VFS)
  end

  def remove_tree(path)
    if File.directory?(path)
      names = Dir.children(path)
      i = 0
      while i < names.size
        remove_tree(File.join(path, names[i]))
        i += 1
      end
      Dir.rmdir(path)
    elsif File.exist?(path)
      File.unlink(path)
    end
  end

  def test_files
    make_tmpdir
    dir = Pathname(tmpdir)
    f = dir + "f.txt"
    assert_false(f.exist?)
    f.write("abc\ndef\n")
    assert_true(f.exist?)
    assert_true(f.file?)
    assert_false(f.directory?)
    assert_true(dir.directory?)
    assert_equal("abc\ndef\n", f.read)
    assert_equal(["abc\n", "def\n"], f.readlines)
    assert_equal(8, f.size)
    assert_false(f.zero?)
    assert_false(f.empty?)
    lines = []
    f.each_line { |l| lines << l }
    assert_equal(["abc\n", "def\n"], lines)
    assert_equal("abc", f.open { |io| io.read(3) })
    g = dir + "g.txt"
    f.rename(g.to_s)
    assert_false(f.exist?)
    g.unlink
    assert_false(g.exist?)
    assert_true(dir.empty?)
  end

  def test_directories
    make_tmpdir
    dir = Pathname(tmpdir)
    (dir + "a").write("")
    (dir + "b").write("")
    d = dir + "d"
    d.mkdir
    (d + "x").write("")
    (d + "y").write("")
    assert_equal([dir + "a", dir + "b", d], dir.children.sort)
    assert_equal([Pathname("x"), Pathname("y")], d.children(false).sort)
    a = []
    d.each_child { |v| a << v }
    assert_equal([d + "x", d + "y"], a.sort)
    assert_equal([Pathname("."), Pathname(".."), Pathname("x"), Pathname("y")], d.entries.sort)
    a = []
    d.each_entry { |v| a << v }
    assert_equal([Pathname("."), Pathname(".."), Pathname("x"), Pathname("y")], a.sort)
    (d + "x").unlink
    (d + "y").unlink
    d.unlink
    assert_false(d.exist?)
  end

  def test_mkpath
    make_tmpdir
    path = Pathname(tmpdir) + "a/b/c/d"
    assert_equal(path, path.mkpath)
    assert_true(path.directory?)
    assert_equal(path, path.mkpath)
  end

  def test_glob
    make_tmpdir
    dir = Pathname(tmpdir)
    (dir + "d").mkdir
    (dir + "d/f").write("abc")
    (dir + "d/e").mkdir
    assert_equal([dir + "d/e", dir + "d/f"], Pathname.glob("#{tmpdir}/d/*").sort)
    a = []
    Pathname.glob("#{tmpdir}/d/*") { |pn| a << pn }
    assert_equal([dir + "d/e", dir + "d/f"], a.sort)
    assert_equal([dir + "d/e", dir + "d/f"], (dir + "d").glob("*").sort)
  end

  # The rest of find needs the find library
  def test_find_without_a_block
    assert_equal(Enumerator, Pathname(tmpdir).find.class)
  end

  def test_getwd
    assert_equal(Pathname(Dir.getwd), Pathname.getwd)
    assert_equal(Pathname(Dir.getwd), Pathname.pwd)
  end
end
