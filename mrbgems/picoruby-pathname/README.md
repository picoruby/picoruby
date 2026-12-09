# picoruby-pathname

`Pathname`, as CRuby's `pathname`, for PicoRuby on the mruby VM.

```ruby
require 'pathname'

pn = Pathname("/usr/bin") + "../lib/ruby"
pn.to_s                                   # => "/usr/lib/ruby"
pn.relative_path_from("/usr/bin").to_s    # => "../lib/ruby"
Pathname("a/./b/../c").cleanpath.to_s     # => "a/c"
Pathname("lib/foo.rb").sub_ext(".c").to_s # => "lib/foo.c"
Pathname("/a/b/c").ascend.map(&:to_s)     # => ["/a/b/c", "/a/b", "/a", "/"]
(Pathname.getwd + "config").children      # => [#<Pathname:...>, ...]
```

## API

As CRuby's (pathname 0.4.0), which this is ported from: the methods of
`pathname_builtin.rb` and `pathname.c` of ruby/ruby.

- Names only, without the file system: `new` (a String, `#to_path` or
  `#to_str`), `Kernel#Pathname`, `to_s` (`to_path`), `==` (`===`, `eql?`),
  `hash`, `<=>`, `+` (`/`), `join`, `parent`, `cleanpath`,
  `relative_path_from`, `root?`, `absolute?`, `relative?`, `each_filename`,
  `ascend`, `descend`, `sub`, `sub_ext`, `basename`, `dirname`, `extname`,
  `split`, `expand_path`
- To `File`: `read`, `binread`, `readlines`, `each_line`, `write`,
  `binwrite`, `open`, `sysopen`, `rename`, `unlink` (`delete`), `chmod`,
  `chown`, `lchmod`, `lchown`, `atime`, `mtime`, `ctime`, `birthtime`,
  `utime`, `lutime`, `truncate`, `readlink`, `make_link`, `make_symlink`,
  `realpath`, `realdirpath`, `fnmatch` (`fnmatch?`), `stat`, `lstat`,
  `ftype`, `mountpoint?`
- To `FileTest`: `exist?`, `file?`, `directory?`, `empty?`, `size`,
  `size?`, `zero?`, `symlink?`, `readable?`, `writable?`, `executable?` and
  the others of `FileTest`
- To `Dir`: `Pathname.getwd` (`pwd`), `Pathname.glob`, `glob`, `children`,
  `each_child`, `entries`, `each_entry`, `mkdir`, `mkpath`, `rmdir`,
  `opendir`
- What pathname.rb of CRuby's standard library adds: `find`, `rmtree` and
  `Pathname.mktmpdir`. Each requires find, fileutils or tmpdir when it is
  called, so it works where the build or the load path has that library.

## Differences from CRuby

- "/" is the only separator: there is no `File::ALT_SEPARATOR` or drive
  letter, as on a POSIX host or the file system of a device.
- A method that goes to `File`, `FileTest` or `Dir` works as far as the
  build has the method there. `stat`, `lstat`, `ftype` and `mountpoint?`
  need a `File::Stat`, which mruby-io does not have, and the arguments of
  `read`, `write`, `open` and the like are those of the build's `File`.
- `Kernel#Pathname` is public.
