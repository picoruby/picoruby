# File::Stat as the executables of the shell (ls) use it. mruby-io has no
# File::Stat; this one answers from mruby-io's methods of File.
unless File.const_defined?(:Stat)
  class File
    class Stat
      def initialize(path)
        raise Errno::ENOENT, path unless File.exist?(path)
        @path = path
      end

      def directory?
        File.directory?(@path)
      end

      def size
        File.size(@path)
      end

      def mtime
        File.mtime(@path)
      end
    end
  end
end
