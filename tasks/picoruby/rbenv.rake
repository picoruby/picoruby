require "digest/sha2"
require "fileutils"

namespace :rbenv do
  def picoruby_version
    File.read("#{MRUBY_ROOT}/include/version.h")[/"(\d+\.\d+\.\d+)"/, 1]
  end

  # rbenv:tarball leaves its files here, and rbenv:release uploads them.
  # The directory is a cache for ruby-build too:
  #   RUBY_BUILD_CACHE_PATH=build/rbenv-release rbenv install picoruby-X.Y.Z
  release_dir = "#{MRUBY_ROOT}/build/rbenv-release"
  tarball_path = lambda { "#{release_dir}/picoruby-#{picoruby_version}.tar.gz" }
  # The commit the tarball is of
  commit_path = lambda { "#{tarball_path.call}.commit" }
  # The definition for ruby-build
  definition_path = lambda { "#{release_dir}/picoruby-#{picoruby_version}" }

  head_commit = lambda { `git -C #{MRUBY_ROOT} rev-parse HEAD`.strip }

  desc "Create the tarball with submodules for rbenv/ruby-build (no upload)"
  task :tarball do
    version = picoruby_version
    prefix = "picoruby-#{version}"

    # Submodules not needed for POSIX build (r2p2-specific)
    exclude_submodules = %w[
      mrbgems/picoruby-r2p2/lib/pico-sdk
      mrbgems/picoruby-r2p2/lib/rp2040js
    ]

    rm_rf release_dir
    mkdir_p release_dir

    # The tracked files of a repository at its HEAD: a copy of the working
    # tree would bring build products and other untracked files with it
    export = lambda do |src, dst|
      rm_rf dst
      mkdir_p dst
      sh "git -C #{src} archive --format=tar HEAD | tar xf - -C #{dst}"
    end
    submodule_paths = lambda do |repo|
      gitmodules = "#{repo}/.gitmodules"
      next [] unless File.exist?(gitmodules)
      File.read(gitmodules).scan(/^\s*path = (.+?)$/).map { |m| m[0].strip }
    end

    dest = "#{release_dir}/#{prefix}"

    puts "==> Exporting picoruby #{version}..."
    export.call(MRUBY_ROOT, dest)

    puts "==> Exporting submodules..."
    submodule_paths.call(MRUBY_ROOT).each do |path|
      next if exclude_submodules.include?(path)

      src = "#{MRUBY_ROOT}/#{path}"

      unless File.exist?("#{src}/.git")
        puts "   SKIP #{path} (not initialized locally)"
        next
      end

      puts "   EXPORT #{path}"
      export.call(src, "#{dest}/#{path}")

      # Nested submodules
      submodule_paths.call(src).each do |nested_path|
        nested_src = "#{src}/#{nested_path}"
        if File.exist?("#{nested_src}/.git")
          puts "   EXPORT #{path}/#{nested_path}"
          export.call(nested_src, "#{dest}/#{path}/#{nested_path}")
        else
          puts "   SKIP #{path}/#{nested_path} (not initialized locally)"
        end
      end
    end

    # Remove broken symlinks (e.g. mbedtls -> pico-sdk which is excluded)
    Dir.glob("#{dest}/**/*", File::FNM_DOTMATCH).each do |path|
      if File.symlink?(path) && !File.exist?(path)
        puts "   REMOVE broken symlink: #{path.sub("#{dest}/", "")}"
        rm path
      end
    end

    # The tarball has no .git: the build reads the commit from this file
    # (MRuby::Build#commit_info) for the version strings
    git = lambda { |args| `git -C #{MRUBY_ROOT} #{args}`.strip }
    File.write("#{dest}/REVISION", <<~REVISION)
      hash=#{git.call("log -1 --format=%h")}
      timestamp=#{git.call("log -1 --format=%ct")}
      branch=#{git.call("branch --show-current")}
    REVISION

    tarball = tarball_path.call
    puts "==> Creating #{File.basename(tarball)}..."
    sh "tar czf #{tarball} -C #{release_dir} #{prefix}"
    rm_rf dest

    sha256 = Digest::SHA256.file(tarball).hexdigest
    File.write(commit_path.call, "#{head_commit.call}\n")

    # build_package_picoruby of ruby-build builds and copies build/host,
    # links irb to picoirb, and installs the gems picoirb runs.
    asset_url = "https://github.com/picoruby/picoruby/releases/download/#{version}/#{File.basename(tarball)}"
    definition = "install_package \"picoruby-#{version}\" \"#{asset_url}##{sha256}\" picoruby\n"
    File.write(definition_path.call, definition)

    puts
    puts "Tarball: #{tarball}"
    puts "SHA256:  #{sha256}"
    puts
    puts "==> ruby-build definition (#{definition_path.call}):"
    puts definition
    puts
    puts "Copy it to share/ruby-build/picoruby-#{version} of the ruby-build plugin."
    puts "To check the tarball before the upload:"
    puts "  RUBY_BUILD_CACHE_PATH=#{release_dir} rbenv install picoruby-#{version}"
  end

  desc "Upload the tarball of rbenv:tarball to the GitHub Release"
  task :release do
    version = picoruby_version
    tag = version
    tarball = tarball_path.call

    unless File.file?(tarball) && File.file?(commit_path.call)
      abort "#{tarball} not found. Run `rake rbenv:tarball` first."
    end

    # The tarball, HEAD and the tag must be of the same commit
    head = head_commit.call
    tarball_commit = File.read(commit_path.call).strip
    unless tarball_commit == head
      abort "The tarball is of #{tarball_commit}, but HEAD is #{head}. Run `rake rbenv:tarball` again."
    end
    # An annotated tag gives a second line, "<commit> refs/tags/<tag>^{}"
    remote_tags = `git -C #{MRUBY_ROOT} ls-remote --tags origin #{tag} #{tag}^{}`
    abort "git ls-remote failed: the remote did not answer." unless $?.success?
    remote_tag = remote_tags.lines.last.to_s.split.first
    if remote_tag.nil?
      abort "Tag '#{tag}' not found on remote. Push it first:\n  git tag #{tag} && git push origin #{tag}"
    end
    unless remote_tag == head
      abort "Tag '#{tag}' on remote is #{remote_tag}, but HEAD is #{head}."
    end

    # The release must already exist
    puts "==> Uploading to GitHub Release #{tag}..."
    sh "gh release upload #{tag} #{tarball} --clobber", chdir: MRUBY_ROOT

    puts
    puts "==> ruby-build definition (#{definition_path.call}):"
    puts File.read(definition_path.call)
  end
end
