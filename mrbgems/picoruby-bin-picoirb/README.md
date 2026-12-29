# picoruby-bin-picoirb

This gem builds `picoirb`, the IRB of CRuby on the host build of PicoRuby (mruby VM).
`picoirb` runs the IRB and Reline gems as they are, with no change.

## Usage

Build the host:

```sh
rake
bin/picoirb
```

The build also installs the gems that `picoirb` runs.
It installs them into `build/host/lib/picoruby/gems`.
This step needs the `gem` command of CRuby and access to rubygems.org.
When the step fails, the build shows a warning and does not stop.

`rake clean` deletes `build/host` and the gems in it.
A `rake` after a build of a different config also deletes `build/host`.
The next build installs the gems again.

To install the gems without a build, run the task:

```sh
rake picoirb:gems
```

This task stops with an error when it cannot install a gem.
Give `GEM_DIR=dir` to install the gems into a different directory.

`picoirb` takes the options of IRB (`-v`, `--noautocomplete` and the others).
It reads `~/.irbrc` and writes `~/.irb_history`, as the `irb` of CRuby does.

## binding.irb

Any program of the host build can call `binding.irb`, with no `require`.
This is the same as in CRuby:

```ruby
def f
  x = 42
  binding.irb   # IRB starts here, and sees x
end
f
```

The first call loads IRB from the gems below.
IRB then replaces `Binding#irb` with its own, and the call goes on to it.
When a gem is missing, `binding.irb` raises `LoadError`.
The message names the missing gems.

## The gems

`Gemfile.lock` of this gem sets the version of each gem.
The build puts the lock into every executable of the host build, because an installed one has no source tree.

- `irb`, `reline`, `pp` and `prism`, and their dependencies.
- The default gems of CRuby that IRB requires at start (`delegate`, `fileutils`, `forwardable`, `shellwords`, `singleton`, `tempfile`, `tmpdir`).
  Thus `picoirb` needs no CRuby installation to run.

The version of `prism` must be the version of the Prism C sources that `mruby-compiler` builds.
`picoirb` stops with a message when the two versions are different.

`rake picoirb:gems` fetches each gem with `gem fetch`.
It compares the gem with the checksum in the lock, and unpacks it with its gemspec.
It compiles no C extension, because `picoirb` reads only the Ruby files.

To change a version, edit `Gemfile` and run `bundle lock` with CRuby:

```sh
bundle lock --gemfile mrbgems/picoruby-bin-picoirb/Gemfile
```

Keep only the `ruby` platform in the lock (`bundle lock --remove-platform`).

## Where picoirb looks for the gems

`picoirb` and `binding.irb` look in these directories, in this order:

1. `lib/picoruby/gems` next to the `bin` directory of the executable (`RbConfig::CONFIG["prefix"]`).
   For `bin/picoirb` and `bin/picoruby` of the repository, this is `build/host/lib/picoruby/gems`.
   When the path of the executable is not known (`RbConfig.ruby` is nil), this directory is not used.
2. The directories of `GEM_PATH` and `GEM_HOME`.

On `$LOAD_PATH`, the directories of `-I` and `RUBYLIB` come before the gems, as in CRuby.

When a gem is missing, `picoirb` shows the missing gems and stops with the exit status 1.
`binding.irb` raises `LoadError` instead.

## rbenv

`ruby-build` installs the host build of PicoRuby with a copy of `build/host`.
When `build/host/bin/picoirb` exists, `ruby-build` makes `irb` a link to it.
Thus the `irb` of an rbenv version of PicoRuby starts `picoirb`.

`ruby-build` then also installs the gems.
It runs `rake picoirb:gems` with `GEM_DIR` set to `lib/picoruby/gems` of the version.
A `ruby-build` that does not have this step makes the link only.

To install the gems again, run the task in the repository:

```sh
rake picoirb:gems GEM_DIR=$(rbenv prefix <version>)/lib/picoruby/gems
```
