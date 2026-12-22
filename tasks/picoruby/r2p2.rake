require "fileutils"

R2P2_GEM_DIR = "#{MRUBY_ROOT}/mrbgems/picoruby-r2p2"
load "#{R2P2_GEM_DIR}/r2p2_config.rb"

ENV["PICO_SDK_PATH"] ||= "#{R2P2_GEM_DIR}/lib/pico-sdk"

def r2p2_mruby_config(vm, board)
  "#{MRUBY_ROOT}/build_config/r2p2-#{vm}-#{board}.rb"
end

def r2p2_def_board(board)
  case board
  when 'pico2_w'
    '-D PICO_PLATFORM=rp2350 -D PICO_BOARD=pico2_w -D USE_WIFI=1'
  when 'pico2'
    '-D PICO_PLATFORM=rp2350 -D PICO_BOARD=pico2'
  when 'pico_w'
    '-D PICO_PLATFORM=rp2040 -D PICO_BOARD=pico_w -D USE_WIFI=1'
  else
    '-D PICO_PLATFORM=rp2040 -D PICO_BOARD=pico'
  end
end

def r2p2_def_build_type(mode)
  case mode
  when 'debug'
    "-D CMAKE_BUILD_TYPE=Debug -D PICORB_DEBUG=1"
  else
    "-D CMAKE_BUILD_TYPE=Release -D NDEBUG=1"
  end
end

def r2p2_def_r2p2_name(vm, board)
  version = File.read("#{MRUBY_ROOT}/include/version.h").match(/#define PICORUBY_VERSION "(.+?)"/)[1]
  "-D R2P2_NAME=R2P2-#{vm.upcase} -D R2P2_BOARD_NAME=#{board.upcase} -D R2P2_VERSION=#{version}"
end

def r2p2_def_picorb_vm(vm)
  vm == 'femtoruby' ? '-D PICORB_VM_MRUBYC=1' : '-D PICORB_VM_MRUBY=1'
end

def r2p2_def_psg_mcp4922_dma
  value = ENV["PICORUBY_PSG_MCP4922_DMA"]
  enabled = !value || !%w[0 off false no n].include?(value.downcase)
  "-D PICORUBY_PSG_MCP4922_DMA=#{enabled ? 'ON' : 'OFF'}"
end

def r2p2_def_psg_pwm_dma
  value = ENV["PICORUBY_PSG_PWM_DMA"]
  enabled = !value || !%w[0 off false no n].include?(value.downcase)
  "-D PICORUBY_PSG_PWM_DMA=#{enabled ? 'ON' : 'OFF'}"
end

def r2p2_build_dir(vm, board, mode)
  "#{MRUBY_ROOT}/build/r2p2/#{vm}/#{board}/#{mode}"
end

namespace :r2p2 do
  desc "Initialize git submodules for R2P2"
  task :setup do
    FileUtils.cd MRUBY_ROOT do
      pico_sdk = "mrbgems/picoruby-r2p2/lib/pico-sdk"
      sh "git submodule update --init --recursive --depth 1 #{pico_sdk}"
      # A shallow update fetches the commit by its hash, and no tag comes
      # with it. r2p2:check_pico_sdk needs the tag. A fetch with --depth
      # cuts the history of a full clone, so do it only without the tag.
      tag = `git -C #{pico_sdk} describe --tags --exact-match 2>/dev/null`.chomp
      unless tag == PICO_SDK_TAG
        sh "git -C #{pico_sdk} fetch --depth 1 origin tag #{PICO_SDK_TAG}"
      end
      sh "git submodule update --init --depth 1 mrbgems/picoruby-r2p2/lib/rp2040js"
    end
  end

  # The firmware of a release: the prod build of each pair, as .uf2.gz and
  # .uf2.zip. A build directory keeps the files of earlier builds, so the
  # files are found by the version and the commit in their names.
  release_targets = [%w[femtoruby pico], %w[picoruby pico2_w]]
  release_files = lambda do
    version = File.read("#{MRUBY_ROOT}/include/version.h").match(/#define PICORUBY_VERSION "(.+?)"/)[1]
    revision = `git -C #{MRUBY_ROOT} rev-parse --short HEAD`.strip
    files = []
    errors = []
    release_targets.each do |vm, board|
      dir = r2p2_build_dir(vm, board, "prod")
      %w[gz zip].each do |ext|
        pattern = "#{dir}/R2P2-#{vm.upcase}-#{version}-#{board.upcase}-*-#{revision}.uf2.#{ext}"
        found = Dir.glob(pattern)
        if found.size == 1
          files << found[0]
        elsif found.empty?
          errors << "no file for #{pattern} (run `rake r2p2:#{vm}:#{board}:prod`)"
        else
          errors << "#{found.size} files for #{pattern}: delete the ones that are not of the release"
        end
      end
    end
    abort "The firmware of #{version} (#{revision}) is not ready:\n  #{errors.join("\n  ")}" unless errors.empty?
    [version, files]
  end

  desc "List the firmware files of this version and commit that r2p2:release uploads"
  task :release_files do
    _version, files = release_files.call
    puts files
  end

  desc "Upload the firmware of this version and commit to the GitHub Release"
  task :release do
    version, files = release_files.call
    # The release must already exist
    sh "gh", "release", "upload", version, *files, "--clobber", chdir: MRUBY_ROOT
  end

  task :check_pico_sdk => :check_pico_sdk_path do
    FileUtils.cd ENV['PICO_SDK_PATH'] do
      if `git describe --tags --exact-match`.chomp != PICO_SDK_TAG
        raise <<~MSG
          pico-sdk #{PICO_SDK_TAG} is not checked out!\n
          Tips for dealing with:\n
          cd #{ENV['PICO_SDK_PATH']} && \\
            git fetch origin --tags && \\
            git checkout #{PICO_SDK_TAG} && \\
            git submodule update --recursive\n
        MSG
      end
    end
  end

  task :check_pico_sdk_path do
    %w(PICO_SDK_PATH).each do |env|
      unless ENV[env]
        raise <<~MSG
          Environment variable `#{env}` does not exist!
        MSG
      end
    end
    # Check that pico-sdk submodules (e.g. tinyusb) are checked out
    pico_sdk_path = ENV['PICO_SDK_PATH']
    unless File.exist?("#{pico_sdk_path}/lib/tinyusb/src/tusb.h")
      raise <<~MSG
        pico-sdk submodules are not checked out!
        Run: cd #{pico_sdk_path} && git submodule update --init --recursive
      MSG
    end
  end

  %w[femtoruby picoruby].each do |vm|
    namespace vm do
      %w[pico pico_w pico2 pico2_w].each do |board|
        config_file = "#{MRUBY_ROOT}/build_config/r2p2-#{vm}-#{board}.rb"
        next unless File.exist?(config_file)

        namespace board do
          %w[debug prod].each do |mode|
            desc "Build R2P2 #{vm} for #{board} (#{mode})"
            task mode => "r2p2:check_pico_sdk" do
              dir = r2p2_build_dir(vm, board, mode)
              FileUtils.mkdir_p dir
              config = r2p2_mruby_config(vm, board)
              # PICORB_DEBUG changes the compile flags of the whole
              # library, so debug and prod must not share a build
              # directory (the build_config appends the same suffix).
              lib_name = "r2p2-#{vm}-#{board}#{mode == 'debug' ? '-debug' : ''}"
              mruby_build_path = "#{MRUBY_ROOT}/build/#{lib_name}"
              FileUtils.cd MRUBY_ROOT do
                sh "MRUBY_CONFIG=#{config} PICORB_BOARD=#{board} #{mode=='debug' ? 'PICORB_DEBUG=1' : ''} rake"
              end
              defs = <<~DEFS
                -D PICORUBY_ROOT=#{MRUBY_ROOT} \
                -D R2P2_GEM_DIR=#{R2P2_GEM_DIR} \
                -D EXTRA_LIBRARY_PATH=#{mruby_build_path}/lib \
                -D EXTRA_INCLUDE_DIR=#{mruby_build_path}/include \
                -D PICO_CYW43_SUPPORTED=1 \
                -D MRUBY_CONFIG=#{lib_name} \
                #{r2p2_def_picorb_vm(vm)} \
                #{r2p2_def_r2p2_name(vm, board)} \
                #{r2p2_def_board(board)} \
                #{r2p2_def_build_type(mode)} \
                #{r2p2_def_psg_mcp4922_dma} \
                #{r2p2_def_psg_pwm_dma}
              DEFS
              sh "cmake -S #{R2P2_GEM_DIR}/cmake -B #{dir} #{defs}"
              sh "cmake --build #{dir}"
            end
          end

          desc "Clean R2P2 #{vm} for #{board} (both debug and prod)"
          task :clean do
            FileUtils.cd MRUBY_ROOT do
              config = r2p2_mruby_config(vm, board)
              if File.exist?(config)
                sh "MRUBY_CONFIG=#{config} rake clean"
                sh "MRUBY_CONFIG=#{config} PICORB_DEBUG=1 rake clean"
              end
            end
            %w[debug prod].each do |mode|
              dir = r2p2_build_dir(vm, board, mode)
              FileUtils.rm_f(Dir["#{dir}/R2P2*.*"]) if Dir.exist? dir
            end
          end
        end
      end
    end
  end
end

# A cross build borrows its `mrbc` from a generated build named for the defines
# it needs (build/mrbc/int32, ...), which installs nothing. Link it into the
# cross build's own bin/ so that a consumer outside rake finds the compiler
# matching the target by the build name alone. R2P2's CMake is the consumer
# today, but every cross build gets the link.
MRuby.each_target do |build|
  next if !build.borrows_mrbc? || build.gems["mruby-bin-mrbc"]
  src = build.mrbcfile
  dst = build.exefile("#{build.build_dir}/bin/mrbc")
  build.products << build.define_installer_outline(src, dst) do
    File.unlink(dst) rescue nil
    File.symlink(src.relative_path_from(File.dirname(dst)), dst)
  end
end
