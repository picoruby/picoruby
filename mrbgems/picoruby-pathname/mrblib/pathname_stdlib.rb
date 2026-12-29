# What pathname.rb of CRuby's standard library adds. Each method requires
# find, fileutils or tmpdir when it is called, so it works where the build
# or the load path has that library.
class Pathname
  def find(ignore_error: true)
    return to_enum(:find, ignore_error: ignore_error) unless block_given?
    require 'find'
    finder = Object.const_get(:Find) #: untyped
    path = @path
    # Find.find hands each path to a block: it has no other interface
    if path == '.'
      finder.find(path, ignore_error: ignore_error) { |f| yield self.class.new(f.delete_prefix('./')) }
    else
      finder.find(path, ignore_error: ignore_error) { |f| yield self.class.new(f) }
    end
    nil
  end

  def rmtree(noop: nil, verbose: nil, secure: nil)
    require 'fileutils'
    fu = Object.const_get(:FileUtils) #: untyped
    fu.rm_rf(@path, noop: noop, verbose: verbose, secure: secure)
    self
  end

  def self.mktmpdir
    dir_class = Dir #: untyped
    require 'tmpdir' unless dir_class.respond_to?(:mktmpdir)
    if block_given?
      # Dir.mktmpdir removes the directory when its block returns
      dir_class.mktmpdir { |dir| yield self.new(dir) }
    else
      self.new(dir_class.mktmpdir)
    end
  end
end
