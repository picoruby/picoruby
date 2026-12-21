# picoruby-etc

`Etc`, as CRuby's `etc`: what the operating system knows about the machine
and its accounts. CRuby libraries read it for their defaults
(concurrent-ruby, minitest and rake size their pools by `Etc.nprocessors`;
DRb and WEBrick resolve a user or group name with `Etc.getpwnam` and
`Etc.getgrnam`; pp prints a `File::Stat`'s owner with `Etc.getpwuid`).
Built into the binary, so `Etc` is there before any `require`, and
`require "etc"` answers `false`, as a second require does on CRuby. For the
mruby VM.

```ruby
Etc.nprocessors          # => 8
Etc.getlogin             # => "alice"
Etc.getpwuid             # => #<struct Etc::Passwd name="alice", passwd="********", uid=501, gid=20, gecos="Alice", dir="/Users/alice", shell="/bin/zsh">
Etc.getpwnam("root").uid # => 0
Etc.getgrgid(0).name     # => "wheel" (macOS), "root" (Linux)
Etc.getgrnam("staff").mem  # => ["root"]
Etc.uname                # => {sysname: "Darwin", nodename: "...", release: "24.6.0", version: "...", machine: "arm64"}
```

## API

- `Etc.nprocessors`: the processors this process may run on. The
  affinity mask on Linux (`sched_getaffinity`, so a container's cpuset
  counts), else `sysconf(_SC_NPROCESSORS_ONLN)`; `GetSystemInfo` on
  Windows.
- `Etc.getlogin`: `getlogin(3)`, then `$USER` when the process has no
  login session (CI, daemons), as CRuby; `nil` when neither answers.
- `Etc.getpwuid(uid = Process.uid)`, `Etc.getpwnam(name)`: an `Etc::Passwd`
  with `name`, `passwd`, `uid`, `gid`, `gecos`, `dir`, `shell`.
- `Etc.getgrgid(gid = Process.gid)`, `Etc.getgrnam(name)`: an `Etc::Group`
  with `name`, `passwd`, `gid`, `mem` (an `Array` of member names).
- `Etc.uname`: a `Hash` with `:sysname`, `:nodename`, `:release`,
  `:version`, `:machine`, from `uname(2)`.

An unknown account raises `ArgumentError` with CRuby's message:
`can't find user for 12345`, `can't find group for nobody-such`.

`Etc::Passwd` and `Etc::Group` are `Struct` classes with the members CRuby
has on every POSIX platform; the BSD-only `change`, `uclass` and `expire`
are not there.

## Notes

- Not here: the `passwd`/`group` enumerators (`getpwent`, `setpwent`,
  `Etc.passwd {}`), `sysconf`, `confstr`, `sysconfdir`, `systmpdir`.
- On Windows only `nprocessors` and `getlogin` are defined: there is no
  passwd or group database and no `uname(2)`, as in CRuby's own guards.
