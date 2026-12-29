module IoT
  # A JSON file. On littlefs, the old contents stay until the file is closed,
  # so a power failure does not leave a half-written file.
  class JsonFile
    attr_reader :path

    def initialize(path)
      @path = path
    end

    # Return nil if the file does not exist or is damaged
    def load
      return nil unless File.exist?(@path)
      text = File.open(@path, "r") { |f| f.read }
      JSON.parse(text.to_s)
    rescue => e
      puts "Cannot read #{@path}: #{e.message}"
      nil
    end

    def save(data)
      text = JSON.generate(data)
      File.open(@path, "w") { |f| f.write(text) }
    end
  end
end
