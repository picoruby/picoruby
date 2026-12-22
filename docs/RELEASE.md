# Release Guide

This document is for the maintainers of the PicoRuby project.
It is also the procedure that Claude Code follows when a maintainer asks for a release.
The examples use the version `4.1.0`.

## Release artifacts

A release of PicoRuby 4.1.0 or later has these artifacts:

| Artifact                      | Build                              | Channel |
|-------------------------------|------------------------------------|---------|
| PicoRuby (host)               | `rake rbenv:tarball`               | ruby-build (`rbenv install`) |
| `picoruby.wasm` and `mrbc`    | `rake wasm:build_release_binaries` | npm (`@picoruby/wasm-wasi`, `@picoruby/mrbc`) |
| R2P2 on FemtoRuby for Pico    | `rake r2p2:femtoruby:pico:prod`    | GitHub Release page |
| R2P2 on PicoRuby for Pico 2 W | `rake r2p2:picoruby:pico2_w:prod`  | GitHub Release page |

## Roles

The maintainer does these tasks:

- Decide the version and the release title.
- Run `rake wasm:npm:login`.
- Start `openocd` and `gdb` in tmux panes.
- Connect the board, and change it between the Pico and the Pico 2 W.
- Approve each step that publishes (see "Approval" below).

Claude Code does the other tasks: the builds, the checks, the tag, the uploads and the definition for ruby-build.

### Approval

These steps change something outside the local machine.
Claude Code asks the maintainer before each of them:

- `git push` of the release commit and of the tag
- `gh release create` and `gh release edit`
- `rake rbenv:release` (it uploads the tarball)
- `rake r2p2:release` (it uploads the firmware)
- `rake wasm:npm:publish`
- A pull request to `rbenv/ruby-build`

A version on npm is permanent.
npm does not accept the same version again, so run `rake wasm:npm:publish` after the other uploads.

## Prerequisites

- `gh` CLI with push access to `picoruby/picoruby`
- An npm account with publish access to the `@picoruby` scope
- Emscripten SDK (`emcc`) in `PATH`
- Node.js
- The toolchain for the Pico boards (`arm-none-eabi-gcc`, CMake)
- CRuby with Bundler, and the `rbenv` command with the `ruby-build` plugin
- A `ruby-build` whose `build_package_picoruby` installs the gems of `picoirb`
- A debug probe, a Pico and a Pico 2 W
- All submodules initialized (`git submodule update --init --recursive`, then `rake r2p2:setup`)

## Step 1: Prepare the release commit

1. Set the version in `include/version.h`.
2. Commit the change.
3. Make sure that the working tree is clean:
   ```bash
   git status --short
   git submodule status
   ```
   `git submodule status` must show no line that starts with `+` or `-`.
   The tarball for ruby-build takes the commit that each submodule has checked out.
4. Run the tests:
   ```bash
   rake test
   ```
5. Push the commit to `master`, and make sure that the CI passes.

All the builds of Step 2 must come from this commit.
Each artifact has the hash of this commit, and the upload tasks of Step 4 compare it with `HEAD`.
Do not add a commit between Step 2 and Step 4.

## Step 2: Build and check

Nothing is published in this step.
Stop the release when a check fails.

### 2-1. PicoRuby (host)

```bash
rake rbenv:tarball
```

The task leaves these files in `build/rbenv-release/`:

- `picoruby-4.1.0.tar.gz`: the tarball
- `picoruby-4.1.0`: the definition for ruby-build, with the SHA256 of the tarball

Copy the definition to the ruby-build plugin:

```bash
cp build/rbenv-release/picoruby-4.1.0 ~/.rbenv/plugins/ruby-build/share/ruby-build/
```

Install from the tarball.
`RUBY_BUILD_CACHE_PATH` gives the tarball to ruby-build, so ruby-build does not download it:

```bash
RUBY_BUILD_CACHE_PATH=$PWD/build/rbenv-release rbenv install picoruby-4.1.0
```

The installation takes about 5 minutes.

Check:

```bash
RBENV_VERSION=picoruby-4.1.0 ruby --version          # shows the new version
RBENV_VERSION=picoruby-4.1.0 ruby -e 'puts 1 + 1'    # shows 2
RBENV_VERSION=picoruby-4.1.0 irb -v                  # shows the version of IRB
echo 'puts 1 + 1' | RBENV_VERSION=picoruby-4.1.0 irb --noautocomplete
```

### 2-2. picoruby.wasm and mrbc

```bash
rake wasm:build_release_binaries
```

This task makes a clean build of `mrbc.wasm`, and of the production and the debug `picoruby.wasm`.

Check `mrbc`:

```bash
echo 'puts 1 + 1' > /tmp/smoke.rb
node mrbgems/picoruby-wasm/npm/mrbc/dist/mrbc.js -o /tmp/smoke.mrb /tmp/smoke.rb
RBENV_VERSION=picoruby-4.1.0 ruby /tmp/smoke.mrb     # shows 2
```

Check `picoruby.wasm`:

```bash
rake wasm:server
```

The server gives the files of `mrbgems/picoruby-wasm/npm/picoruby/dist` on port 8080.
Open `http://localhost:8080/` in a browser.
Make sure that the tutorial page runs a Ruby script and that the console of the browser shows no error.

### 2-3. R2P2 on FemtoRuby for Pico

```bash
rake r2p2:femtoruby:pico:prod
```

The files are in `build/r2p2/femtoruby/pico/prod/`:

- `R2P2-FEMTORUBY-<version>-PICO-<date>-<hash>.elf`
- `R2P2-FEMTORUBY-<version>-PICO-<date>-<hash>.uf2.gz`
- `R2P2-FEMTORUBY-<version>-PICO-<date>-<hash>.uf2.zip`

Check on the board:

1. The maintainer connects the Pico to the debug probe.
2. The maintainer starts `openocd-rp2040` and `gdb-pico` in tmux panes.
3. Claude Code writes the ELF file to the board through the open `gdb` session.
   Use Step 7 of the `pico-debug` skill (`.claude/skills/pico-debug/SKILL.md`).
4. Claude Code opens the serial console of the board and sends these lines:
   ```
   irb
   puts RUBY_DESCRIPTION
   puts 1 + 1
   ```
   The description must show the new version and the hash of the release commit.

Claude Code does not start `openocd` or `gdb`, and it does not write the firmware in a different way.
Claude Code uses only the serial port of the board that is behind the debug probe.

### 2-4. R2P2 on PicoRuby for Pico 2 W

1. The maintainer changes the board to the Pico 2 W.
2. The maintainer stops `openocd`, and starts `openocd-rp2350` and `gdb-pico` again.

```bash
rake r2p2:picoruby:pico2_w:prod
```

The files are in `build/r2p2/picoruby/pico2_w/prod/`, with `R2P2-PICORUBY-<version>-PICO2_W-` at the start of each name.
Do the same check as in 2-3.

### 2-5. Check the artifacts

```bash
rake wasm:npm:check
rake r2p2:release_files
```

`rake wasm:npm:check` makes sure that each WASM file has the version and the hash of `HEAD`.
`rake r2p2:release_files` shows the 4 firmware files of the version and the hash of `HEAD`.
It stops when a file is missing, or when two files match (two builds on different dates).

## Step 3: Tag and draft release

```bash
git tag 4.1.0
git push origin 4.1.0
gh release create 4.1.0 --title '<title>' --notes '<notes>' --draft
```

The tag must be on the release commit of Step 1.

## Step 4: Upload and publish

The maintainer runs `rake wasm:npm:login` before this step.

```bash
rake rbenv:release
rake r2p2:release
rake wasm:npm:whoami
rake wasm:npm:publish
gh release edit 4.1.0 --draft=false
```

No task of this step builds.
Each task uploads the files that Step 2 made and checked:

- `rake rbenv:release` uploads the tarball of `rake rbenv:tarball`.
  It stops when the tarball, `HEAD` and the tag on the remote are not the same commit.
- `rake r2p2:release` uploads the 4 files that `rake r2p2:release_files` shows.
- `rake wasm:npm:publish` runs `rake wasm:npm:check`, and then publishes these packages:
  - `@picoruby/mrbc` with the version `4.1.0`
  - `@picoruby/wasm-wasi` with the version `4.1.0` and the tag `latest`
  - `@picoruby/wasm-wasi` with the version `4.1.0-debug` and the tag `debug`

## Step 5: Check the published release

```bash
rake wasm:npm:versions
gh release view 4.1.0 --json assets --jq '.assets[].name'
```

The release must have 5 assets: the tarball and 4 firmware files.

Check the public URL of the tarball with an installation that uses no cache:

```bash
rbenv uninstall -f picoruby-4.1.0
rbenv install picoruby-4.1.0
```

## Step 6: ruby-build

Send `build/rbenv-release/picoruby-4.1.0` to `rbenv/ruby-build` as a pull request.
The file goes to `share/ruby-build/picoruby-4.1.0`.

## Reference

### What `rake rbenv:tarball` does

1. Exports the source tree via `git archive`
2. Exports each submodule via `git archive` into the export (excluding
   r2p2-specific ones: pico-sdk, rp2040js). Thus the tarball has only
   tracked files.
3. Removes the symlinks that point into an excluded submodule
4. Writes a `REVISION` file with the hash, the time and the branch of the commit.
   The tarball has no `.git`, so the build reads the file for the version strings.
5. Creates a `.tar.gz` and computes SHA256
6. Writes the commit of `HEAD` to a file next to the tarball
7. Writes and prints the definition for ruby-build

Each run gives a tarball with a different SHA256.
Thus `rake rbenv:release` uploads the file of this task, and it does not make a new one.

### What ruby-build does

The definition is one `install_package` line with the `picoruby` build step.
The step is `build_package_picoruby` in `bin/ruby-build`:

1. It builds the host build and copies `build/host` to the prefix.
2. It links `ruby` to `picoruby`.
3. When the build has `picoirb`, it links `irb` to `picoirb`.
4. When the source has `mrbgems/picoruby-bin-picoirb/Gemfile.lock`, it runs `rake picoirb:gems`.
   `GEM_DIR` is `lib/picoruby/gems` of the prefix.

PicoRuby 3.0.0 has a different `picoirb` that needs no gem, and its source does not have the lock.
Thus step 4 does not run for it.

`rbenv install` needs CRuby as the current `ruby`, with the `gem` command.
It also needs access to github.com (Mbed TLS) and rubygems.org.

### Why the tarball is necessary

GitHub's default source archive (`/archive/<tag>.tar.gz`) does not include git submodules.
PicoRuby depends on several submodules (mruby, mruby-compiler, mrubyc and others).
Thus `rake rbenv:tarball` makes a tarball that has them.

### npm packages of a development version

`rake wasm:npm:publish_head` builds and publishes `@picoruby/wasm-wasi` with the tags `head` and `head-debug`.
The version has the date, for example `4.1.0-head.20261222`.
This task is not part of a release.
