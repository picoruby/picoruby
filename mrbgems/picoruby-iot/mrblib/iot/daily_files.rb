module IoT
  # One JSON file for each day, such as 2026-12-14.json, in one directory
  class DailyFiles
    # dir: the directory of the files. The parent directory must exist.
    # keep: the number of files that delete_old keeps
    def initialize(dir, keep: 30)
      @dir = dir
      @keep = keep
      Dir.mkdir(dir) unless Dir.exist?(dir)
    end

    # date: "2026-12-14"
    def save(date, data)
      JsonFile.new(path(date)).save(data)
    end

    # Return nil if the file does not exist or is damaged
    def load(date)
      JsonFile.new(path(date)).load
    end

    # Return the data of the newest file that is not damaged, or nil
    def newest
      names = file_names
      while name = names.pop
        data = JsonFile.new("#{@dir}/#{name}").load
        return data unless data.nil?
      end
      nil
    end

    # Delete the oldest files, and keep the newest ones
    def delete_old
      names = file_names
      while @keep < names.size
        File.unlink("#{@dir}/#{names.shift}")
      end
    end

    # ["2026-12-13", "2026-12-14"], oldest first
    def dates
      names = file_names
      # @type var dates: Array[String]
      dates = []
      i = 0
      while i < names.size
        dates << names[i][0, 10].to_s
        i += 1
      end
      dates
    end

    private

    def path(date)
      "#{@dir}/#{date}.json"
    end

    # ["2026-12-13.json", "2026-12-14.json"], oldest first
    def file_names
      # @type var names: Array[String]
      names = []
      dir = Dir.open(@dir)
      while name = dir.read
        names << name if date_file?(name)
      end
      dir.close
      names.sort
    end

    # "2026-12-14.json"
    def date_file?(name)
      return false unless name.length == 15 && name.end_with?(".json")
      return false unless name[4] == "-" && name[7] == "-"
      i = 0
      while i < 10
        unless i == 4 || i == 7 || "0123456789".include?(name[i].to_s)
          return false
        end
        i += 1
      end
      true
    end
  end
end
