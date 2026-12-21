class LoadError < StandardError
  if RUBY_ENGINE == "mruby"
    # The feature that could not be loaded, as given to require or load.
    # mruby/c exceptions carry no instance variables.
    attr_accessor :path
  end
end

module Kernel

  def require(name)
    return false if __required?(name)
    result = extern(name)
    if result == :lazy
      # A built-in gem the build initializes on require (mruby's
      # spec.lazy_init), not initialized yet. With
      # PICORB_REQUIRE_LOAD_PATH_FIRST (the host build, default.rb) a file
      # on the load path wins over it, so that a program's own copy of a
      # library is the one loaded; a built-in initialized at boot is taken
      # as before, whatever the load path has.
      path = $__require_load_path_first ? __require_find(name) : nil
      return __require_found(path) if path
      # Loaded under each name the gem is required by (bigdecimal and
      # bigdecimal/util), so that no file is loaded over it by another
      names = __require_lazy_init(name)
      i = 0
      names_size = names.size
      while i < names_size
        $LOADED_FEATURES << names[i]
        i += 1
      end
      return true
    end
    if result != nil
      $LOADED_FEATURES << name
      return !!result
    end
    __require_file(name)
  end

  def load(path) # steep:ignore MethodArityMismatch
    result = extern(path, true)
    if result != nil
      $LOADED_FEATURES << path
      return !!result
    end
    __require_load_file(path, true)
  end

  # The helpers of require and load. They are called on the receiver of
  # require, which is any object, so a name that a class may well define
  # for itself (load_paths, load_file, required?) would be taken from it:
  # load in a class with its own load_paths called that one.
  #
  # The mruby VM parts are chosen by RUBY_ENGINE, not respond_to?: mruby/c
  # has respond_to? only from picoruby-metaprog, which a build with core
  # alone does not have.

  def __require_load_error(name)
    e = LoadError.new("cannot load such file -- #{name}")
    e.path = name if RUBY_ENGINE == "mruby"
    e
  end

  # Initializes the lazy built-in gem required as name and answers the
  # names it is required by (extern). mruby records a gem as initialized
  # before its init runs, so a gem whose init raised (through a file it
  # required, say) counts as initialized and is not initialized again in
  # this process: its names are remembered in $__require_lazy_failed, and a
  # later require of one raises LoadError rather than record a gem that
  # never was there. extern hands the names back after the failure without
  # an init, for that same reason. The record is read again in the rescue:
  # the init that raised may be a dependency's, inside this gem's own init,
  # recorded there meanwhile. A file the init required may have required
  # the gem back, and that require listed it as loaded (mruby had it
  # recorded): unlisted, a failed gem is not a loaded feature.
  def __require_lazy_init(name)
    failed = $__require_lazy_failed
    if failed && failed.include?(name)
      e = LoadError.new("cannot load such file -- #{name} (the built-in #{name} failed to initialize earlier in this process and is not initialized again)")
      e.path = name
      raise e
    end
    begin
      extern(name, true)
    rescue Exception => e
      names = extern(name, true)
      i = 0
      names_size = names.size
      while i < names_size
        $LOADED_FEATURES.delete(names[i])
        i += 1
      end
      $__require_lazy_failed = ($__require_lazy_failed || []).concat(names)
      raise e
    end
  end

  def __required?(name)
    $LOADED_FEATURES.include?(name)
  end

  # Where to look for name: nowhere but itself when absolute, the working
  # directory for ./ and ../, else the load path. load (cwd: true) goes on
  # to the working directory after the load path, as CRuby's does.
  def __require_load_paths(name, cwd = false)
    if name.start_with?("/")
      [""] # Absolute paths are not relative to any load path
    elsif name.start_with?("./") || name.start_with?("../")
      [File.expand_path(".")]
    elsif cwd
      ($LOAD_PATH || []) + [File.expand_path(".")]
    else
      $LOAD_PATH || []
    end
  end

  # The path a found file is loaded under: its real path, as CRuby's
  # require has it, so that __FILE__ and a caller's path agree with
  # __dir__ (which resolves links) when the load path runs through a
  # symbolic link, and a feature reached through two links is one feature.
  # The File of picoruby-vfs has no realpath and the VFS no links: the path
  # as found, which is also the answer when the real path cannot be read
  # (the file went away between the search and here). mruby only: mruby/c's
  # respond_to? is picoruby-metaprog's.
  def __require_real_path(path)
    return path unless RUBY_ENGINE == "mruby" && File.respond_to?(:realpath)
    begin
      File.realpath(path)
    rescue StandardError
      path
    end
  end

  def __require_load_file(name_with_ext, cwd = false)
    path = ""
    lps = __require_load_paths(name_with_ext, cwd)
    lpi = 0
    while lpi < lps.size
      path = File.expand_path(name_with_ext, lps[lpi])
      File.file?(path) ? break : path = ""
      lpi += 1
    end
    if path.empty?
      raise __require_load_error(name_with_ext)
    else
      path = __require_real_path(path)
      sandbox = Sandbox.new('require')
      begin
        if RUBY_ENGINE == "mruby"
          # mruby VM: run the file on this task. The sandbox task cannot be
          # waited on from a frame the VM entered through C (const_missing,
          # inherited, a sort block, ...): the scheduler never switches to
          # it there, and wait would spin forever. See Sandbox#run_inline.
          sandbox.load_file(path, inline: true)
        else
          sandbox.load_file(path)
          err = sandbox.error and raise err
        end
        $LOADED_FEATURES << name_with_ext unless __required?(name_with_ext)
      ensure
        # close, not terminate: terminate leaves the task in the scheduler
        # and registered as a GC root, so every require leaks one task.
        sandbox.close
      end
      true
    end
  end

  # The file for name on its load paths, .mrb before .rb when name has no
  # source extension; nil when there is none
  def __require_find(name)
    lps = __require_load_paths(name)
    lpi = 0
    exts = if name.end_with?(".rb") || name.end_with?(".mrb")
             [""]
           else
             [".mrb", ".rb"]
           end
    while lpi < lps.size
      ei = 0
      while ei < exts.size
        path = File.expand_path("#{name}#{exts[ei]}", lps[lpi])
        return path if File.file?(path)
        ei += 1
      end
      lpi += 1
    end
    nil
  end

  # Loads the file __require_find found, under its real path; false when
  # that is loaded already
  def __require_found(path)
    path = __require_real_path(path)
    # A file still loading further up is not loaded again, as CRuby
    # has it for a circular require: an autoload for a constant the
    # file is defining asks for the file it is in.
    return false if __required?(path) || $__require_loading.include?(path)
    $__require_loading << path
    begin
      __require_load_file(path)
    ensure
      $__require_loading.pop
    end
  end

  def __require_file(name)
    path = __require_find(name)
    raise __require_load_error(name) if path.nil?
    __require_found(path)
  end

end

$LOADED_FEATURES = ["require"]
# The paths require is loading, innermost last
$__require_loading = []
# The Array exists from here on; code that sets the load path changes
# it in place (`clear`, `<<`), as `$LOAD_PATH` is read-only in CRuby.
$LOAD_PATH = []
# $: and $" are the same Arrays under their short names
$: = $LOAD_PATH
$" = $LOADED_FEATURES

if RUBY_ENGINE == 'mruby/c'
  class Object
    include Kernel
  end
  begin
    require "posix-io"
  rescue LoadError
    # maybe non-posix
  end
  require "sandbox"
end
