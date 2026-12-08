# dup of the IO (picoruby-posix-io) and the Dir (picoruby-dir) of FemtoRuby
# on POSIX (issue #614). The tests are here as this gem runs on FemtoRuby
# only: a test directory in those two gems would put them into the test
# binary of PicoRuby, which has mruby-io and mruby-dir.
class PosixDupTest < Picotest::Test
  PATH = "/tmp/picoruby_posix_dup_test.txt"

  def test_file_dup_has_a_descriptor_of_its_own
    File.open(PATH, "w") { |f| f.write("hello") }
    file = File.open(PATH, "r")
    copy = file.dup
    assert_equal File, copy.class
    assert_equal file.path, copy.path
    assert_true copy.fileno != file.fileno
    file.close
    assert_false copy.closed?
    assert_equal "hello", copy.read
    copy.close
    File.unlink(PATH)
  end

  def test_dup_of_a_closed_file_raises
    File.open(PATH, "w") { |f| f.write("x") }
    file = File.open(PATH, "r")
    file.close
    assert_raise(IOError) { file.dup }
    File.unlink(PATH)
  end

  def test_dir_cannot_be_copied
    dir = Dir.new("/")
    assert_raise(TypeError) { dir.dup }
    assert_false dir.read.nil?
    dir.close
  end
end
