# picoruby-bin-picoirb

This gem builds `picoirb`, the IRB of CRuby on the host build of PicoRuby (mruby VM).
`picoirb` runs the IRB and Reline gems as they are, with no change.

## Usage

Build the host, and install the gems that `picoirb` runs:

```sh
rake
rake picoirb:gems
bin/picoirb
```

`rake picoirb:gems` needs the `gem` command of CRuby and access to rubygems.org.
It installs the gems into `build/host/lib/picoruby/gems`.
Give `GEM_DIR=dir` to install them into a different directory.

`rake clean` deletes `build/host` and the gems in it.
A `rake` after a build of a different config also deletes `build/host`.
Then run `rake picoirb:gems` again.

`picoirb` takes the options of IRB (`-v`, `--noautocomplete` and the others).
It reads `~/.irbrc` and writes `~/.irb_history`, as the `irb` of CRuby does.

## The gems

`Gemfile.lock` of this gem sets the version of each gem.
The build puts the lock into the executable, because an installed `picoirb` has no source tree.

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

`picoirb` looks in these directories, in this order:

1. `lib/picoruby/gems` next to the `bin` directory of the executable.
   For `bin/picoirb` of the repository, this is `build/host/lib/picoruby/gems`.
2. The directories of `GEM_PATH` and `GEM_HOME`.

The directories of `RUBYLIB` come before the gems on `$LOAD_PATH`, as in CRuby.

When a gem is missing, `picoirb` shows the missing gems and stops with the exit status 1.

## rbenv

`ruby-build` installs the host build of PicoRuby with a copy of `build/host`.
When `build/host/bin/picoirb` exists, `ruby-build` makes `irb` a link to it.
Thus the `irb` of an rbenv version of PicoRuby starts `picoirb`.

`ruby-build` does not install the gems.
Install them into the version with `GEM_DIR`:

```sh
rake picoirb:gems GEM_DIR=$(rbenv prefix <version>)/lib/picoruby/gems
```
