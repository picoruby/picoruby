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

- Decide the release title, and the version of the next release.
- Enable release immutability in the settings of the repository (one time only).
- Run `rake wasm:npm:login`.
- Run `rake wasm:npm:publish` in a terminal, because npm asks for a one-time password.
- Open the tutorial page in a browser (Step 2-2).
- Start `openocd` and `gdb` in tmux panes.
- Connect the board, and change it between the Pico and the Pico 2 W.
- Approve each step that publishes (see "Approval" below).

Claude Code does the other tasks: the builds, the checks, the tag, the uploads, the definition for ruby-build and the commits after the release.

### Approval

These steps change something outside the local machine.
Claude Code asks the maintainer before each of them:

- `git push` of the release commit and of the tag
- `gh release create` and `gh release edit`
- `rake rbenv:release` (it uploads the tarball)
- `rake r2p2:release` (it uploads the firmware)
- `rake wasm:npm:publish`
- A pull request to `rbenv/ruby-build`
- `git push` of the commit in `mrbgems/picoruby-funicular` and of the commit after the release (Step 7)

A version on npm is permanent.
npm does not accept the same version again, so run `rake wasm:npm:publish` after the other uploads.

A published release on GitHub is permanent too (see "Immutable release" below).

### Pushes

Claude Code pushes over HTTPS with the credentials of `gh`.
Its shell cannot give the passphrase of an SSH key, so a push to an SSH remote fails there.

```bash
git -c credential.helper= -c credential.helper='!gh auth git-credential' push https://github.com/picoruby/picoruby.git <ref>
```

The command changes no configuration file.
Each `git push` of this document is a push in this form.
For another repository, change the URL.

## Prerequisites

- `gh` CLI with push access to `picoruby/picoruby`
- An npm account with publish access to the `@picoruby` scope
- Emscripten SDK (`emcc`) in `PATH`
- Node.js
- The toolchain for the Pico boards (`arm-none-eabi-gcc`, CMake)
- CRuby with Bundler, and the `rbenv` command with the `ruby-build` plugin
- A debug probe, a Pico and a Pico 2 W
- All submodules initialized (`git submodule update --init --recursive`, then `rake r2p2:setup`)
- Release immutability enabled for `picoruby/picoruby`

### Immutable release

The releases of PicoRuby are immutable releases of GitHub.
When a release is published, GitHub locks its tag and its assets.
GitHub also makes a signed attestation of the release, which has the digest of each asset.
Thus a user can verify a firmware file with `gh release verify-asset`, and the release needs no checksum file.

Make sure that the setting is on:

```bash
gh api repos/picoruby/picoruby/immutable-releases --jq .enabled    # shows true
```

A draft release is not locked.
Upload all the assets to the draft, and publish the release last.
After that, no asset can be added, changed or deleted, and the tag cannot move.
When a published asset is wrong, release a new version.

## Step 1: Prepare the release commit

`include/version.h` already has the version of this release.
Step 7 of the release before this one set it.
Thus this step does not change the version.

1. Make sure that `include/version.h` has the version of this release:
   ```bash
   grep PICORUBY_VERSION include/version.h    # shows "4.1.0"
   ```
2. Make sure that the working tree is clean:
   ```bash
   git status --short
   git submodule status
   ```
   `git submodule status` must show no line that starts with `+` or `-`.
   The tarball for ruby-build takes the commit that each submodule has checked out.
   When a change stays, commit it before the release.
3. Run the tests:
   ```bash
   rake test
   ```
4. Push `master`, and make sure that the CI passes.

The `HEAD` of `master` is now the release commit.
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

Make sure that the plugin is on the branch that the check must use.
The `master` branch of `rbenv/ruby-build` is the correct one:

```bash
git -C ~/.rbenv/plugins/ruby-build branch --show-current
```

When an installation of this version exists, remove it first:

```bash
rbenv uninstall -f picoruby-4.1.0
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
WASM_BUILD=dist rake wasm:server
```

The server gives the production files of `mrbgems/picoruby-wasm/npm/picoruby/dist` on port 8080.
Without `WASM_BUILD`, the server gives the debug files.
Claude Code starts the server, and the maintainer opens `http://localhost:8080/` in a browser.
Make sure that the tutorial page runs a Ruby script and that the console of the browser shows no error.
Claude Code stops the server after the check.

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
gh api repos/picoruby/picoruby/immutable-releases --jq .enabled    # must show true
git tag 4.1.0
git push origin 4.1.0                                              # in the form of "Pushes"
gh release create 4.1.0 --title '<title>' --notes-file <notes file> --generate-notes --notes-start-tag 4.0.5 --verify-tag --draft
```

The tag must be on the release commit of Step 1.
Stop when the setting is not `true`: a release that is published without it has no attestation.

### Release notes

The release notes have two parts:

- The notes file, which Claude Code writes and the maintainer approves
- The list of the merged pull requests, which `--generate-notes` adds after the notes file

`--notes-start-tag` is the tag of the release before this one.
The list has the pull requests after that tag, and it gives the name of each contributor.
The list does not have the commits that went to `master` without a pull request.
Thus read those commits too for the notes file:

```bash
git log --first-parent --merges --format='%s %b' 4.0.5..HEAD       # the pull requests
git log --first-parent --no-merges --format='%s' 4.0.5..HEAD       # the other commits
```

The notes file has these sections:

| Section    | Contents |
|------------|----------|
| Highlights | The main changes, and the changes that can break a program |
| Install    | The `rbenv install` command, the npm packages and the names of the firmware files |
| Verify     | The `gh release verify-asset` commands (see "How a user verifies a firmware file") |

Keep the notes file out of the repository.
Only the Highlights section changes much between releases.

The title and the notes stay editable after the release is published.
The immutability locks only the tag and the assets.

## Step 4: Upload and publish

The maintainer runs `rake wasm:npm:login` before this step.

```bash
rake rbenv:release
rake r2p2:release
gh release view 4.1.0 --json assets --jq '.assets[].name'    # 5 assets
rake wasm:npm:whoami
rake wasm:npm:publish                                         # the maintainer, in a terminal
rake wasm:npm:versions                                        # about 2 minutes later
gh release edit 4.1.0 --draft=false
```

`gh release edit 4.1.0 --draft=false` locks the release.
Run it only when the draft has the 5 assets: the tarball and 4 firmware files.

`rake rbenv:release` reads the tag from the `origin` remote.
When `origin` is an SSH remote, the task stops in the shell of Claude Code (see "Pushes").
Then give the HTTPS form of the URL to git for this command only:

```bash
GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=url.https://github.com/.insteadOf GIT_CONFIG_VALUE_0=git@github.com: rake rbenv:release
```

`rake wasm:npm:publish` needs a one-time password, so the maintainer runs it in a terminal.
The task has no step that skips a package that is already on npm.
When it stops after the first package, do not run it again: publish the other packages one by one.

The registry of npm needs time.
For about 1 minute after a publish, `npm view` answers 404 for the new version.
The 3 packages take about 2 minutes in all.
Wait and check again before a conclusion.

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
gh release view 4.1.0 --json isImmutable,assets --jq '.isImmutable, .assets[].name'
gh release verify 4.1.0
```

The release must be immutable, and it must have 5 assets: the tarball and 4 firmware files.
`gh release verify` shows the attestation of the release with the digest of each asset.

Verify the files that Step 2 made against the attestation:

```bash
gh release verify-asset 4.1.0 build/rbenv-release/picoruby-4.1.0.tar.gz
rake r2p2:release_files | xargs -n 1 gh release verify-asset 4.1.0
```

Check the public URL of the tarball with an installation that uses no cache:

```bash
rbenv uninstall -f picoruby-4.1.0
rbenv install picoruby-4.1.0
```

## Step 6: ruby-build

Send `build/rbenv-release/picoruby-4.1.0` to `rbenv/ruby-build` as a pull request.
The file goes to `share/ruby-build/picoruby-4.1.0`.
The pull request has this file only, as one commit.

Make the commit in a worktree, so the checkout of the plugin does not change.
The `upstream` remote of the plugin is `rbenv/ruby-build`:

```bash
git -C ~/.rbenv/plugins/ruby-build fetch upstream
git -C ~/.rbenv/plugins/ruby-build worktree add --no-track -b add-picoruby-4.1.0 <directory> upstream/master
cp build/rbenv-release/picoruby-4.1.0 <directory>/share/ruby-build/
```

Commit the file in `<directory>`.
Then install with the `bin/ruby-build` of the worktree, and do the checks of Step 2-1 with the commands in `<prefix>/bin`:

```bash
<directory>/bin/ruby-build picoruby-4.1.0 <prefix>
```

Push the branch to the fork of the maintainer, and make the pull request:

```bash
gh pr create --repo rbenv/ruby-build --base master --head <user>:add-picoruby-4.1.0 --title 'Add PicoRuby 4.1.0' --body-file <file>
```

## Step 7: After the release

This step starts the development of the next version.
Do it after Step 5 passes.

### 7-1. Give the WASM files to Funicular

The `funicular` gem has a copy of the WASM files in `mrbgems/picoruby-funicular/lib/funicular/vendor/`.
Each WASM file has the hash of the release commit.
Thus the release commit cannot have the WASM files of its own build.
The copy goes into a commit after the release.

Do this part before a change of `include/version.h`.
`HEAD` must be the release commit.

Build the test runtime, which `rake copy_wasm` also copies:

```bash
MRUBY_CONFIG=picoruby-wasm-test rake clean
MRUBY_CONFIG=picoruby-wasm-test rake all
```

Do not run `rake wasm:build_release_artifacts` here.
It builds the release binaries again, and the copy must be the files that Step 4 published.

Copy the files:

```bash
rake wasm:npm:check
cd mrbgems/picoruby-funicular
rake copy_wasm
```

`rake copy_wasm` copies the files that Step 2 made.
Thus the gem has the same `picoruby.wasm` and `mrbc.wasm` as the npm packages of the release.

Commit the change in `mrbgems/picoruby-funicular`, and push it to `master` of `picoruby/funicular`.

The tarball of the release has the copy of an earlier build.
The host build does not use the copy, so the tarball is correct.

### 7-2. Set the next version

1. Set the version of the next release in `include/version.h`, for example `4.1.1`.
2. Commit this change and the new commit of `mrbgems/picoruby-funicular` as one commit.
3. Push the commit to `master`.

The builds of a commit after this one have the next version.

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

ruby-build does not install the gems of `picoirb`.
The host build installs them into `build/host/lib/picoruby/gems`, and step 1 copies them to the prefix.
When the build cannot install the gems, it shows a warning and goes on.
`picoirb` then names the missing gems at start.

`rbenv install` needs CRuby as the current `ruby`, with the `gem` command.
It also needs access to github.com (Mbed TLS) and rubygems.org.

### How a user verifies a firmware file

A user downloads the file and verifies it with the `gh` command:

```bash
gh release download 4.1.0 --repo picoruby/picoruby --pattern 'R2P2-PICORUBY-4.1.0-PICO2_W-*.uf2.gz'
gh release verify-asset 4.1.0 R2P2-PICORUBY-4.1.0-PICO2_W-<date>-<hash>.uf2.gz --repo picoruby/picoruby
```

The attestation is of the `.uf2.gz` and the `.uf2.zip` files, not of the `.uf2` file in them.
Verify the file before the extraction.

The attestation tells that the file is an asset of the release of `picoruby/picoruby` and that it did not change.
It does not tell how the file was built: the maintainer builds the firmware on a local machine.

The tarball for ruby-build is an asset of the same release, so the attestation has its digest too.
ruby-build does not use the attestation: it compares the tarball with the SHA256 in the definition.

### Why the tarball is necessary

GitHub's default source archive (`/archive/<tag>.tar.gz`) does not include git submodules.
PicoRuby depends on several submodules (mruby, mruby-compiler, mrubyc and others).
Thus `rake rbenv:tarball` makes a tarball that has them.

### npm packages of a development version

`rake wasm:npm:publish_head` builds and publishes `@picoruby/wasm-wasi` with the tags `head` and `head-debug`.
The version has the date, for example `4.1.0-head.20261222`.
This task is not part of a release.
