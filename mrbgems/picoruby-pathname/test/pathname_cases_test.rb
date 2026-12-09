# Generated from test/pathname/test_pathname.rb of ruby/ruby: its
# table-driven cases, with the values CRuby gives on a POSIX host
class PathnameCasesTest < Picotest::Test
  def test_cleanpath_aggressive
    assert_equal("/", Pathname.new("/").cleanpath.to_s)
    assert_equal(".", Pathname.new("").cleanpath.to_s)
    assert_equal(".", Pathname.new(".").cleanpath.to_s)
    assert_equal("..", Pathname.new("..").cleanpath.to_s)
    assert_equal("a", Pathname.new("a").cleanpath.to_s)
    assert_equal("/", Pathname.new("/.").cleanpath.to_s)
    assert_equal("/", Pathname.new("/..").cleanpath.to_s)
    assert_equal("/a", Pathname.new("/a").cleanpath.to_s)
    assert_equal(".", Pathname.new("./").cleanpath.to_s)
    assert_equal("..", Pathname.new("../").cleanpath.to_s)
    assert_equal("a", Pathname.new("a/").cleanpath.to_s)
    assert_equal("a/b", Pathname.new("a//b").cleanpath.to_s)
    assert_equal("a", Pathname.new("a/.").cleanpath.to_s)
    assert_equal("a", Pathname.new("a/./").cleanpath.to_s)
    assert_equal(".", Pathname.new("a/..").cleanpath.to_s)
    assert_equal(".", Pathname.new("a/../").cleanpath.to_s)
    assert_equal("/a", Pathname.new("/a/.").cleanpath.to_s)
    assert_equal("..", Pathname.new("./..").cleanpath.to_s)
    assert_equal("..", Pathname.new("../.").cleanpath.to_s)
    assert_equal("..", Pathname.new("./../").cleanpath.to_s)
    assert_equal("..", Pathname.new(".././").cleanpath.to_s)
    assert_equal("/", Pathname.new("/./..").cleanpath.to_s)
    assert_equal("/", Pathname.new("/../.").cleanpath.to_s)
    assert_equal("/", Pathname.new("/./../").cleanpath.to_s)
    assert_equal("/", Pathname.new("/.././").cleanpath.to_s)
    assert_equal("a/b/c", Pathname.new("a/b/c").cleanpath.to_s)
    assert_equal("b/c", Pathname.new("./b/c").cleanpath.to_s)
    assert_equal("a/c", Pathname.new("a/./c").cleanpath.to_s)
    assert_equal("a/b", Pathname.new("a/b/.").cleanpath.to_s)
    assert_equal(".", Pathname.new("a/../.").cleanpath.to_s)
    assert_equal("/a", Pathname.new("/../.././../a").cleanpath.to_s)
    assert_equal("../../d", Pathname.new("a/b/../../../../c/../d").cleanpath.to_s)
    assert_equal("/", Pathname.new("///").cleanpath.to_s)
    assert_equal("/a", Pathname.new("///a").cleanpath.to_s)
    assert_equal("/", Pathname.new("///..").cleanpath.to_s)
    assert_equal("/", Pathname.new("///.").cleanpath.to_s)
    assert_equal("/", Pathname.new("///a/../..").cleanpath.to_s)
  end

  def test_cleanpath_conservative
    assert_equal("/", Pathname.new("/").cleanpath(true).to_s)
    assert_equal(".", Pathname.new("").cleanpath(true).to_s)
    assert_equal(".", Pathname.new(".").cleanpath(true).to_s)
    assert_equal("..", Pathname.new("..").cleanpath(true).to_s)
    assert_equal("a", Pathname.new("a").cleanpath(true).to_s)
    assert_equal("/", Pathname.new("/.").cleanpath(true).to_s)
    assert_equal("/", Pathname.new("/..").cleanpath(true).to_s)
    assert_equal("/a", Pathname.new("/a").cleanpath(true).to_s)
    assert_equal(".", Pathname.new("./").cleanpath(true).to_s)
    assert_equal("..", Pathname.new("../").cleanpath(true).to_s)
    assert_equal("a/", Pathname.new("a/").cleanpath(true).to_s)
    assert_equal("a/b", Pathname.new("a//b").cleanpath(true).to_s)
    assert_equal("a/.", Pathname.new("a/.").cleanpath(true).to_s)
    assert_equal("a/.", Pathname.new("a/./").cleanpath(true).to_s)
    assert_equal("a/..", Pathname.new("a/../").cleanpath(true).to_s)
    assert_equal("/a/.", Pathname.new("/a/.").cleanpath(true).to_s)
    assert_equal("..", Pathname.new("./..").cleanpath(true).to_s)
    assert_equal("..", Pathname.new("../.").cleanpath(true).to_s)
    assert_equal("..", Pathname.new("./../").cleanpath(true).to_s)
    assert_equal("..", Pathname.new(".././").cleanpath(true).to_s)
    assert_equal("/", Pathname.new("/./..").cleanpath(true).to_s)
    assert_equal("/", Pathname.new("/../.").cleanpath(true).to_s)
    assert_equal("/", Pathname.new("/./../").cleanpath(true).to_s)
    assert_equal("/", Pathname.new("/.././").cleanpath(true).to_s)
    assert_equal("a/b/c", Pathname.new("a/b/c").cleanpath(true).to_s)
    assert_equal("b/c", Pathname.new("./b/c").cleanpath(true).to_s)
    assert_equal("a/c", Pathname.new("a/./c").cleanpath(true).to_s)
    assert_equal("a/b/.", Pathname.new("a/b/.").cleanpath(true).to_s)
    assert_equal("a/..", Pathname.new("a/../.").cleanpath(true).to_s)
    assert_equal("/a", Pathname.new("/../.././../a").cleanpath(true).to_s)
    assert_equal("a/b/../../../../c/../d", Pathname.new("a/b/../../../../c/../d").cleanpath(true).to_s)
    assert_equal("/", Pathname.new("//").cleanpath(true).to_s)
  end

  def test_has_trailing_separator_
    assert_equal(false, Pathname.new("").__send__(:has_trailing_separator?, "/"))
    assert_equal(false, Pathname.new("").__send__(:has_trailing_separator?, "///"))
    assert_equal(false, Pathname.new("").__send__(:has_trailing_separator?, "a"))
    assert_equal(true, Pathname.new("").__send__(:has_trailing_separator?, "a/"))
  end

  def test_del_trailing_separator
    assert_equal("/", Pathname.new("").__send__(:del_trailing_separator, "/"))
    assert_equal("/a", Pathname.new("").__send__(:del_trailing_separator, "/a"))
    assert_equal("/a", Pathname.new("").__send__(:del_trailing_separator, "/a/"))
    assert_equal("/a", Pathname.new("").__send__(:del_trailing_separator, "/a//"))
    assert_equal(".", Pathname.new("").__send__(:del_trailing_separator, "."))
    assert_equal(".", Pathname.new("").__send__(:del_trailing_separator, "./"))
    assert_equal(".", Pathname.new("").__send__(:del_trailing_separator, ".//"))
    assert_equal("/", Pathname.new("").__send__(:del_trailing_separator, "///"))
    assert_equal("//a", Pathname.new("").__send__(:del_trailing_separator, "//a"))
    assert_equal("//a", Pathname.new("").__send__(:del_trailing_separator, "//a/"))
    assert_equal("//a", Pathname.new("").__send__(:del_trailing_separator, "//a//"))
    assert_equal("//a/b", Pathname.new("").__send__(:del_trailing_separator, "//a/b"))
    assert_equal("//a/b", Pathname.new("").__send__(:del_trailing_separator, "//a/b/"))
    assert_equal("//a/b", Pathname.new("").__send__(:del_trailing_separator, "//a/b//"))
    assert_equal("//a/b/c", Pathname.new("").__send__(:del_trailing_separator, "//a/b/c"))
    assert_equal("//a/b/c", Pathname.new("").__send__(:del_trailing_separator, "//a/b/c/"))
    assert_equal("//a/b/c", Pathname.new("").__send__(:del_trailing_separator, "//a/b/c//"))
    assert_equal("///a", Pathname.new("").__send__(:del_trailing_separator, "///a/"))
  end

  def test_plus
    assert_equal("/", (Pathname.new("/") + Pathname.new("/")).to_s)
    assert_equal("a/b", (Pathname.new("a") + Pathname.new("b")).to_s)
    assert_equal("a", (Pathname.new("a") + Pathname.new(".")).to_s)
    assert_equal("b", (Pathname.new(".") + Pathname.new("b")).to_s)
    assert_equal(".", (Pathname.new(".") + Pathname.new(".")).to_s)
    assert_equal("/b", (Pathname.new("a") + Pathname.new("/b")).to_s)
    assert_equal("/", (Pathname.new("/") + Pathname.new("..")).to_s)
    assert_equal(".", (Pathname.new("a") + Pathname.new("..")).to_s)
    assert_equal("a", (Pathname.new("a/b") + Pathname.new("..")).to_s)
    assert_equal("../..", (Pathname.new("..") + Pathname.new("..")).to_s)
    assert_equal("/c", (Pathname.new("/") + Pathname.new("../c")).to_s)
    assert_equal("c", (Pathname.new("a") + Pathname.new("../c")).to_s)
    assert_equal("a/c", (Pathname.new("a/b") + Pathname.new("../c")).to_s)
    assert_equal("../../c", (Pathname.new("..") + Pathname.new("../c")).to_s)
    assert_equal("a//b/d//e", (Pathname.new("a//b/c") + Pathname.new("../d//e")).to_s)
    assert_equal("//foo/var/bar", (Pathname.new("//foo/var") + Pathname.new("bar")).to_s)
  end

  def test_parent
    assert_equal("/", Pathname.new("/").parent.to_s)
    assert_equal("/", Pathname.new("/a").parent.to_s)
    assert_equal("/a", Pathname.new("/a/b").parent.to_s)
    assert_equal("/a/b", Pathname.new("/a/b/c").parent.to_s)
    assert_equal(".", Pathname.new("a").parent.to_s)
    assert_equal("a", Pathname.new("a/b").parent.to_s)
    assert_equal("a/b", Pathname.new("a/b/c").parent.to_s)
    assert_equal("..", Pathname.new(".").parent.to_s)
    assert_equal("../..", Pathname.new("..").parent.to_s)
  end

  def test_relative_
    assert_equal(true, Pathname.new("").relative?)
    assert_equal(false, Pathname.new("/").relative?)
    assert_equal(false, Pathname.new("/a").relative?)
    assert_equal(false, Pathname.new("/..").relative?)
    assert_equal(true, Pathname.new("a").relative?)
    assert_equal(true, Pathname.new("a/b").relative?)
    assert_equal(true, Pathname.new("A:.").relative?)
    assert_equal(true, Pathname.new("A:").relative?)
    assert_equal(true, Pathname.new("A:/").relative?)
    assert_equal(true, Pathname.new("A:/a").relative?)
  end

  def test_relative_path_from
    assert_equal("../a", Pathname.new(Pathname.new("a")).relative_path_from("b").to_s)
    assert_equal("../a", Pathname.new("a").relative_path_from("b").to_s)
    assert_equal("../a", Pathname.new("a").relative_path_from("b/").to_s)
    assert_equal("../a", Pathname.new("a/").relative_path_from("b").to_s)
    assert_equal("../a", Pathname.new("a/").relative_path_from("b/").to_s)
    assert_equal("../a", Pathname.new("/a").relative_path_from("/b").to_s)
    assert_equal("../a", Pathname.new("/a").relative_path_from("/b/").to_s)
    assert_equal("../a", Pathname.new("/a/").relative_path_from("/b").to_s)
    assert_equal("../a", Pathname.new("/a/").relative_path_from("/b/").to_s)
    assert_equal("../b", Pathname.new("a/b").relative_path_from("a/c").to_s)
    assert_equal("../a", Pathname.new("../a").relative_path_from("../b").to_s)
    assert_equal("a", Pathname.new("a").relative_path_from(".").to_s)
    assert_equal("..", Pathname.new(".").relative_path_from("a").to_s)
    assert_equal(".", Pathname.new(".").relative_path_from(".").to_s)
    assert_equal(".", Pathname.new("..").relative_path_from("..").to_s)
    assert_equal("..", Pathname.new("..").relative_path_from(".").to_s)
    assert_equal("c/d", Pathname.new("/a/b/c/d").relative_path_from("/a/b").to_s)
    assert_equal("../..", Pathname.new("/a/b").relative_path_from("/a/b/c/d").to_s)
    assert_equal("../../../../e", Pathname.new("/e").relative_path_from("/a/b/c/d").to_s)
    assert_equal("../b/c", Pathname.new("a/b/c").relative_path_from("a/d").to_s)
    assert_equal("../a", Pathname.new("/../a").relative_path_from("/b").to_s)
    assert_equal("../../a", Pathname.new("../a").relative_path_from("b").to_s)
    assert_equal(".", Pathname.new("/a/../../b").relative_path_from("/b").to_s)
    assert_equal("..", Pathname.new("a/..").relative_path_from("a").to_s)
    assert_equal(".", Pathname.new("a/../b").relative_path_from("b").to_s)
    assert_equal("a", Pathname.new("a").relative_path_from("b/..").to_s)
    assert_equal("b/c", Pathname.new("b/c").relative_path_from("b/..").to_s)
    assert_raise(ArgumentError) { Pathname.new("/").relative_path_from(".").to_s }
    assert_raise(ArgumentError) { Pathname.new(".").relative_path_from("/").to_s }
    assert_raise(ArgumentError) { Pathname.new("a").relative_path_from("..").to_s }
    assert_raise(ArgumentError) { Pathname.new(".").relative_path_from("..").to_s }
  end

  def test_descend
    assert_equal(["/", "/a", "/a/b", "/a/b/c"], Pathname.new("/a/b/c").descend.map { |v| v.to_s })
    assert_equal(["a", "a/b", "a/b/c"], Pathname.new("a/b/c").descend.map { |v| v.to_s })
    assert_equal([".", "./a", "./a/b", "./a/b/c"], Pathname.new("./a/b/c").descend.map { |v| v.to_s })
    assert_equal(["a/"], Pathname.new("a/").descend.map { |v| v.to_s })
  end

  def test_ascend
    assert_equal(["/a/b/c", "/a/b", "/a", "/"], Pathname.new("/a/b/c").ascend.map { |v| v.to_s })
    assert_equal(["a/b/c", "a/b", "a"], Pathname.new("a/b/c").ascend.map { |v| v.to_s })
    assert_equal(["./a/b/c", "./a/b", "./a", "."], Pathname.new("./a/b/c").ascend.map { |v| v.to_s })
    assert_equal(["a/"], Pathname.new("a/").ascend.map { |v| v.to_s })
  end

  def test_pathsub
    assert_equal("a.o", Pathname.new("a.c").sub(/\.c\z/, ".o").to_s)
  end

  def test_pathsubext
    assert_equal("a.o", Pathname.new("a.c").sub_ext(".o").to_s)
    assert_equal("a.o", Pathname.new("a.c++").sub_ext(".o").to_s)
    assert_equal("a.png", Pathname.new("a.gif").sub_ext(".png").to_s)
    assert_equal("ruby.tar.bz2", Pathname.new("ruby.tar.gz").sub_ext(".bz2").to_s)
    assert_equal("d/a.o", Pathname.new("d/a.c").sub_ext(".o").to_s)
    assert_equal("foo", Pathname.new("foo.exe").sub_ext("").to_s)
    assert_equal("lex.yy.o", Pathname.new("lex.yy.c").sub_ext(".o").to_s)
    assert_equal("fooaa.o", Pathname.new("fooaa").sub_ext(".o").to_s)
    assert_equal("d.e/aa.o", Pathname.new("d.e/aa").sub_ext(".o").to_s)
    assert_equal("long_enough.bug-3664", Pathname.new("long_enough.not_to_be_embedded[ruby-core:31640]").sub_ext(".bug-3664").to_s)
  end

  def test_root_
    assert_equal(true, Pathname.new("/").root?)
    assert_equal(true, Pathname.new("//").root?)
    assert_equal(true, Pathname.new("///").root?)
    assert_equal(false, Pathname.new("").root?)
    assert_equal(false, Pathname.new("a").root?)
  end
end
