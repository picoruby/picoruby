require 'open3'

PICORUBY_BIN = 'picoruby'

assert('picoruby reports an unhandled exception') do
  out, err, status = Open3.capture3(cmd_bin(PICORUBY_BIN), '-e', 'raise "boom"')

  assert_equal('', out)
  assert_match('*boom (RuntimeError)*', err)
  assert_false(status.success?)
end

# -I and RUBYLIB, as ruby(1) has them: -I directories first, then RUBYLIB's,
# then what the build put on $LOAD_PATH; a library in one of them loads
require 'tmpdir'

assert('picoruby -I puts the directory first on the load path and requires from it') do
  Dir.mktmpdir do |dir|
    File.write(File.join(dir, 'libone.rb'), "LIBONE = :one\n")
    out, err, status = Open3.capture3(cmd_bin(PICORUBY_BIN), '-I', dir, '-e', 'require "libone"; puts $LOAD_PATH[0]; p LIBONE')
    assert_equal('', err)
    assert_true(status.success?)
    assert_equal("#{dir}\n:one\n", out)
  end
end

assert('picoruby -Idir (attached) and two -I keep their order') do
  Dir.mktmpdir do |a|
    Dir.mktmpdir do |b|
      out, err, status = Open3.capture3(cmd_bin(PICORUBY_BIN), "-I#{a}", '-I', b, '-e', 'puts $LOAD_PATH[0, 2]')
      assert_equal('', err)
      assert_true(status.success?)
      assert_equal("#{a}\n#{b}\n", out)
    end
  end
end

assert('RUBYLIB follows the -I directories, in its own order, empty entries dropped') do
  Dir.mktmpdir do |a|
    Dir.mktmpdir do |b|
      Dir.mktmpdir do |c|
        env = { 'RUBYLIB' => "#{b}::#{c}:" }
        out, err, status = Open3.capture3(env, cmd_bin(PICORUBY_BIN), '-I', a, '-e', 'puts $LOAD_PATH[0, 3]')
        assert_equal('', err)
        assert_true(status.success?)
        assert_equal("#{a}\n#{b}\n#{c}\n", out)
      end
    end
  end
end

assert('picoruby -I makes a relative directory absolute, as ruby(1) does') do
  Dir.mktmpdir do |dir|
    cwd = Dir.chdir(dir) { Dir.pwd }   # getcwd's spelling, symlinks resolved
    args = ['-I', 'lib', '-I', 'a/./b/../c//d/', '-I', './kept', '-I', '~/x', '-I', '/abs/../y']
    out, err, status = Open3.capture3(cmd_bin(PICORUBY_BIN), *args, '-e', 'puts $LOAD_PATH[0, 5]', chdir: dir)
    assert_equal('', err)
    assert_true(status.success?)
    assert_equal(["#{cwd}/lib", "#{cwd}/a/c/d", "./kept", "#{ENV['HOME']}/x", "/y"], out.split("\n"))
  end
end

assert('picoruby -I takes a list of directories, as ruby(1) does') do
  out, err, status = Open3.capture3(cmd_bin(PICORUBY_BIN), '-I', '/a::/b', '-e', 'puts $LOAD_PATH[0, 2]')
  assert_equal('', err)
  assert_true(status.success?)
  assert_equal("/a\n/b\n", out)
end

assert('RUBYLIB entries stay as they are written, as ruby(1) has them') do
  out, err, status = Open3.capture3({ 'RUBYLIB' => 'rel:./dot' }, cmd_bin(PICORUBY_BIN), '-e', 'puts $LOAD_PATH[0, 2]')
  assert_equal('', err)
  assert_true(status.success?)
  assert_equal("rel\n./dot\n", out)
end

assert('picoruby -I without a directory is an error') do
  out, err, status = Open3.capture3(cmd_bin(PICORUBY_BIN), '-I')
  assert_match('*No directory specified for -I*', err)
  assert_false(status.success?)
end

# -r library, as ruby(1) has it: `require "library"`, so that -I and
# RUBYLIB answer it; an argument that names a file here loads that file

assert('picoruby -r requires the library from an -I directory') do
  Dir.mktmpdir do |dir|
    File.write(File.join(dir, 'libtwo.rb'), "LIBTWO = :two\n")
    out, err, status = Open3.capture3(cmd_bin(PICORUBY_BIN), '-I', dir, '-r', 'libtwo', '-e', 'p LIBTWO; p require("libtwo")')
    assert_equal('', err)
    assert_true(status.success?)
    assert_equal(":two\nfalse\n", out)
  end
end

assert('picoruby -r requires the library from RUBYLIB') do
  Dir.mktmpdir do |dir|
    File.write(File.join(dir, 'libthree.rb'), "LIBTHREE = :three\n")
    out, err, status = Open3.capture3({ 'RUBYLIB' => dir }, cmd_bin(PICORUBY_BIN), '-r', 'libthree', '-e', 'p LIBTHREE')
    assert_equal('', err)
    assert_true(status.success?)
    assert_equal(":three\n", out)
  end
end

assert('picoruby -r of a file path loads that file, as before') do
  Dir.mktmpdir do |dir|
    Dir.mkdir(File.join(dir, 'lib'))
    File.write(File.join(dir, 'lib', 'libfour.rb'), "LIBFOUR = :four\n")
    out, err, status = Open3.capture3(cmd_bin(PICORUBY_BIN), '-r', 'lib/libfour.rb', '-e', 'p LIBFOUR', chdir: dir)
    assert_equal('', err)
    assert_true(status.success?)
    assert_equal(":four\n", out)
  end
end

assert('picoruby -r of a library that is nowhere stops with LoadError') do
  out, err, status = Open3.capture3(cmd_bin(PICORUBY_BIN), '-r', 'no_such_library', '-e', 'p :ran')
  assert_equal('', out)
  assert_match('*cannot load such file -- no_such_library*', err)
  assert_false(status.success?)
end

assert('picoruby -r of a library that raises stops the program') do
  Dir.mktmpdir do |dir|
    File.write(File.join(dir, 'libraise.rb'), "raise 'libraise failed'\n")
    out, err, status = Open3.capture3(cmd_bin(PICORUBY_BIN), '-I', dir, '-r', 'libraise', '-e', 'p :ran')
    assert_equal('', out)
    assert_match('*libraise failed*', err)
    assert_false(status.success?)
  end
end
