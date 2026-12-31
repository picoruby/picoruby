# picoruby-rbconfig

`RbConfig`, as CRuby's `rbconfig`: the path of the running interpreter and
the `CONFIG` table that CRuby libraries read when they load (the logger gem
requires `rbconfig`; concurrent-ruby, minitest and thor read
`CONFIG["host_os"]`; thor builds the interpreter's path from `bindir`,
`ruby_install_name` and `EXEEXT`). Built into the binary, so `RbConfig` is
there before any `require`, and `require "rbconfig"` answers `false`, as a
second require does on CRuby. For the mruby VM.

```ruby
RbConfig.ruby                      # => "/path/to/build/host/bin/picoruby"
RbConfig::CONFIG["host_os"]        # => "darwin24"
RbConfig::CONFIG["bindir"]         # => "/path/to/build/host/bin"
RbConfig::CONFIG["ruby_install_name"]  # => "picoruby"
```

## API

- `RbConfig.ruby`: the real path of the running executable (`/proc/self/exe`
  on Linux, `_NSGetExecutablePath` on macOS, `GetModuleFileName` on
  Windows), or `nil` where there is none (bare metal).
- `RbConfig::CONFIG`: a `Hash` of `String` to `String`, filled once at boot:

| key | value |
|-----|-------|
| `ruby_install_name`, `RUBY_INSTALL_NAME` | the executable's basename without `EXEEXT`; `"picoruby"` when the path is unknown |
| `bindir` | the executable's directory (`""` when unknown) |
| `prefix`, `exec_prefix` | the directory above `bindir` |
| `libdir`, `rubylibdir`, `sitelibdir`, `datadir` | `prefix/lib`, `libdir/picoruby`, `rubylibdir/site_ruby`, `prefix/share` |
| `host_os`, `target_os` | the OS half of `MRUBY_PLATFORM` (`"linux"`, `"mingw-ucrt"`), on macOS with the major version of the kernel (`"darwin24"`) |
| `host_cpu`, `target_cpu` | its CPU half (`"arm64"`, `"x86_64"`) |
| `host`, `target`, `arch`, `platform` | `MRUBY_PLATFORM` |
| `ruby_version`, `RUBY_PROGRAM_VERSION` | `RUBY_VERSION` |
| `MAJOR`, `MINOR`, `TEENY` | its parts, `TEENY` `"0"` when `RUBY_VERSION` has two |
| `EXEEXT` | `".exe"` on Windows, else `""` |
| `DLEXT` | `"bundle"` on macOS, else `"so"` |
| `GCC` | `"yes"` under a GCC-compatible compiler, else `"no"` |

`bindir + "/" + ruby_install_name + EXEEXT` is `RbConfig.ruby`.

The platform values, but for the version of the kernel on macOS, are decided
at compile time by mruby's `include/mruby/platform.h`, in the `cpu-os`
spelling CRuby's patterns match (`/darwin/`, `/mingw|mswin/`), unlike
`RUBY_PLATFORM`, which PicoRuby reads from `uname` at run time
(`"arm64-Darwin"`).

## Notes

- The directory keys are where CRuby would install its library. PicoRuby's
  library is compiled into the binary, so they name no files; code that uses
  them as path prefixes (backtrace cleaning) gets consistent strings.
- Not here: `MAKEFILE_CONFIG`, `DESTDIR`, `TOPDIR`, `RbConfig.expand`, and
  the compiler keys (`CC`, `CFLAGS`), which belong to CRuby's build;
  `UNICODE_VERSION`.
- picoruby-metaprog has `RbConfig.ruby` for the mruby/c VM.
