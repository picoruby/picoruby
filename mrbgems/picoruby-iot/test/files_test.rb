class IoTFilesTest < Picotest::Test
  def setup
    require "iot"
    # Where picoruby-vfs is built in, its Dir and File stand for mruby-dir's
    # and mruby-io's only in part, and ENV is nil. The tests of the file
    # system go on the builds without it.
    skip("picoruby-vfs is in this build") if Object.const_defined?(:VFS)
    @dir = "#{ENV['TMPDIR'] || '/tmp'}/picoruby_iot_test_#{rand(1_000_000)}"
    Dir.mkdir(@dir)
  end

  def teardown
    return if @dir.nil?
    remove_dir("#{@dir}/log")
    remove_dir(@dir)
  end

  def remove_dir(dir)
    return unless Dir.exist?(dir)
    names = Dir.children(dir)
    names.each do |name|
      path = "#{dir}/#{name}"
      File.unlink(path) unless Dir.exist?(path)
    end
    Dir.rmdir(dir) if Dir.children(dir).empty?
  end

  def test_json_file
    file = IoT::JsonFile.new("#{@dir}/a.json")
    assert_nil(file.load)
    file.save({ "a" => [1, "\xE3\x81\x82"] })
    assert_equal({ "a" => [1, "\xE3\x81\x82"] }, file.load)
  end

  def test_damaged_json_file
    path = "#{@dir}/a.json"
    File.open(path, "w") { |f| f.write("{\"a\":") }
    assert_nil(IoT::JsonFile.new(path).load)
  end

  def test_daily_files_make_the_directory
    files = IoT::DailyFiles.new("#{@dir}/log")
    assert(Dir.exist?("#{@dir}/log"))
    assert_nil(files.newest)
    assert_equal([], files.dates)
  end

  def test_daily_files_newest
    files = IoT::DailyFiles.new("#{@dir}/log")
    files.save("2026-12-14", { "n" => 14 })
    files.save("2026-12-13", { "n" => 13 })
    assert_equal({ "n" => 14 }, files.newest)
    assert_equal({ "n" => 13 }, files.load("2026-12-13"))
    assert_nil(files.load("2026-12-12"))
    assert_equal(["2026-12-13", "2026-12-14"], files.dates)
  end

  def test_daily_files_skip_a_damaged_file
    files = IoT::DailyFiles.new("#{@dir}/log")
    files.save("2026-12-13", { "n" => 13 })
    File.open("#{@dir}/log/2026-12-14.json", "w") { |f| f.write("{") }
    assert_equal({ "n" => 13 }, files.newest)
  end

  def test_daily_files_ignore_other_files
    files = IoT::DailyFiles.new("#{@dir}/log")
    File.open("#{@dir}/log/outbox.json", "w") { |f| f.write("[]") }
    File.open("#{@dir}/log/2026-12-1x.json", "w") { |f| f.write("{}") }
    assert_equal([], files.dates)
  end

  def test_daily_files_delete_old
    files = IoT::DailyFiles.new("#{@dir}/log", keep: 2)
    files.save("2026-12-12", {})
    files.save("2026-12-14", {})
    files.save("2026-12-13", {})
    files.delete_old
    assert_equal(["2026-12-13", "2026-12-14"], files.dates)
  end
end
