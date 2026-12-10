# The loading and dumping methods of CRuby's YAML (Psych), with their
# keywords and errors. The expected values are CRuby's (psych 5.5.1).
class YAMLPsychAPITest < Picotest::Test
  class TextReader
    def initialize(text)
      @text = text
    end

    def read
      @text
    end
  end

  class TextWriter
    attr_reader :text

    def initialize
      @text = ""
    end

    def write(s)
      @text << s
      s.bytesize
    end
  end

  # is_a? of an instance, as mruby/c has no Class#superclass
  def test_error_classes
    assert_true(YAML::Exception.new.is_a?(RuntimeError))
    assert_true(YAML::SyntaxError.new.is_a?(YAML::Exception))
    assert_true(YAML::BadAlias.new.is_a?(YAML::Exception))
    assert_true(YAML::AliasesNotEnabled.new.is_a?(YAML::BadAlias))
    assert_true(YAML::AnchorNotDefined.new.is_a?(YAML::BadAlias))
    assert_true(YAML::DisallowedClass.new.is_a?(YAML::Exception))
    assert_false(YAML::DisallowedClass.new.is_a?(YAML::BadAlias))
  end

  def test_an_empty_document
    assert_equal(nil, YAML.load(""))
    assert_equal(nil, YAML.load("# a comment\n\n"))
    assert_equal(nil, YAML.safe_load(""))
    assert_equal(false, YAML.unsafe_load(""))
    assert_equal({}, YAML.load("", fallback: {}))
    assert_equal(nil, YAML.unsafe_load("", fallback: nil))
  end

  def test_load_reads_an_io
    assert_equal({"a" => 1}, YAML.load(TextReader.new("a: 1\n")))
  end

  def test_load_takes_an_alias_only_when_asked
    assert_raise(YAML::AliasesNotEnabled, "Alias parsing was not enabled. To enable it, pass `aliases: true` to `Psych::load` or `Psych::safe_load`.") { YAML.load("a: &x 1\nb: *x\n") }
    assert_raise(YAML::AliasesNotEnabled) { YAML.safe_load("a: &x 1\nb: [*x]\n") }
    assert_raise(YAML::AliasesNotEnabled) { YAML.load("d: &d\n  k: 1\ne:\n  <<: *d\n") }
    assert_equal({"a" => 1, "b" => 1}, YAML.load("a: &x 1\nb: *x\n", aliases: true))
    assert_equal({"a" => 1, "b" => 1}, YAML.unsafe_load("a: &x 1\nb: *x\n"))
    # An anchor that no alias uses is fine
    assert_equal({"a" => 1, "b" => 2}, YAML.load("a: &x 1\nb: 2\n"))
  end

  def test_an_unknown_anchor
    assert_raise(YAML::AnchorNotDefined, "An alias referenced an unknown anchor: y") { YAML.unsafe_load("b: *y\n") }
  end

  def test_load_permits_a_symbol_and_safe_load_does_not
    assert_equal({"a" => :b}, YAML.load("a: :b\n"))
    assert_raise(YAML::DisallowedClass, "Tried to load unspecified class: Symbol") { YAML.safe_load("a: :b\n") }
    assert_raise(YAML::DisallowedClass) { YAML.safe_load("a: [1, :b]\n") }
    assert_equal({"a" => :b}, YAML.safe_load("a: :b\n", permitted_classes: [Symbol]))
    assert_equal({"a" => :b}, YAML.unsafe_load("a: :b\n"))
  end

  def test_permitted_symbols
    assert_equal({"a" => :b}, YAML.safe_load("a: :b\n", permitted_classes: [Symbol], permitted_symbols: [:b]))
    assert_raise(YAML::DisallowedClass) { YAML.safe_load("a: :c\n", permitted_classes: [Symbol], permitted_symbols: [:b]) }
    assert_raise(YAML::DisallowedClass) { YAML.safe_load("a: :b\n", permitted_symbols: [:b]) }
    assert_raise(YAML::DisallowedClass) { YAML.load("a: :c\n", permitted_symbols: [:b]) }
  end

  def test_symbolize_names
    doc = YAML.load("a:\n  b: 1\nl:\n  - c: 3\n", symbolize_names: true)
    assert_equal({a: {b: 1}, l: [{c: 3}]}, doc)
    assert_equal([:a, :l], doc.keys)
    assert_equal({a: 1}, YAML.unsafe_load("a: 1\n", symbolize_names: true))
    assert_equal({a: 1}, YAML.safe_load("a: 1\n", symbolize_names: true))
  end

  def test_freeze
    skip("no frozen objects on this VM") unless "".respond_to?(:frozen?)
    doc = YAML.load("a:\n  - b\n", freeze: true)
    assert_true(doc.frozen?)
    assert_true(doc["a"].frozen?)
    assert_true(doc["a"][0].frozen?)
    assert_true(doc.keys[0].frozen?)
    assert_false(YAML.load("a: b\n")["a"].frozen?)
  end

  def test_an_unknown_keyword
    assert_raise(ArgumentError) { YAML.load("a: 1\n", bogus: 1) }
  end

  def path
    if Object.const_defined?(:VFS)
      unless VFS::VOLUMES.any? { |v| v[:mountpoint] == "/" }
        fs = Littlefs.new(:flash, label: "YAMLTEST")
        fs.mkfs
        VFS.mount(fs, "/")
      end
      "/picoruby_yaml_psych_test.yml"
    else
      "#{ENV['TMPDIR'] || '/tmp'}/picoruby_yaml_psych_test.yml"
    end
  end

  def write_file(text)
    if Object.const_defined?(:VFS)
      skip("no Littlefs in this binary") unless Object.const_defined?(:Littlefs)
    end
    File.open(path, "w") { |f| f.write(text) }
    path
  end

  def teardown
    File.unlink(path) if File.exist?(path)
  end

  def test_load_file_and_its_keywords
    file = write_file("a: :b\n")
    assert_equal({a: :b}, YAML.load_file(file, symbolize_names: true))
    assert_raise(YAML::DisallowedClass) { YAML.safe_load_file(file) }
    assert_equal({"a" => :b}, YAML.safe_load_file(file, permitted_classes: [Symbol]))
    assert_equal({"a" => :b}, YAML.unsafe_load_file(file))
  end

  def test_load_file_of_an_empty_file
    file = write_file("")
    assert_equal(nil, YAML.load_file(file))
    assert_equal(nil, YAML.safe_load_file(file))
    assert_equal(false, YAML.unsafe_load_file(file))
  end

  def test_dump_to_an_io
    io = TextWriter.new
    assert_equal(io.object_id, YAML.dump({"a" => 1}, io).object_id)
    assert_equal("a: 1\n", io.text)
    # Options are taken, as Psych takes them, in place of the io
    assert_equal("a: 1\n", YAML.dump({"a" => 1}, {line_width: 10}))
  end

  def test_safe_dump
    assert_equal("a: 1\nl:\n  - x\n", YAML.safe_dump({"a" => 1, "l" => ["x"]}))
    assert_raise(YAML::DisallowedClass, "Tried to dump unspecified class: Symbol(:b)") { YAML.safe_dump({"a" => :b}) }
    assert_raise(YAML::DisallowedClass, "Tried to dump unspecified class: Symbol(:a)") { YAML.safe_dump({a: 1}) }
    assert_raise(YAML::DisallowedClass, "Tried to dump unspecified class: Object") { YAML.safe_dump([Object.new]) }
    assert_equal("a: 1\n", YAML.safe_dump({a: 1}, permitted_classes: [Symbol]))
    assert_raise(YAML::DisallowedClass) { YAML.safe_dump({"a" => :c}, permitted_classes: [Symbol], permitted_symbols: [:b]) }
    assert_equal("a: 1\n", YAML.safe_dump({a: 1}, stringify_names: true))
  end

  def test_safe_dump_of_a_shared_object
    list = [1]
    assert_raise(YAML::BadAlias, "Tried to dump an aliased object") { YAML.safe_dump({"a" => list, "b" => list}) }
    assert_equal("a:\n  - 1\nb:\n  - 1\n", YAML.safe_dump({"a" => list, "b" => list}, aliases: true))
    s = "x"
    assert_equal("a: x\nb: x\n", YAML.safe_dump({"a" => s, "b" => s}))
  end

  def test_tag_tables
    YAML.add_tag("!picoruby_test", String)
    assert_equal("String", YAML.load_tags["!picoruby_test"])
    assert_equal("!picoruby_test", YAML.dump_tags[String])
    # As CRuby's: remove_type removes a domain type, not a tag
    assert_equal(nil, YAML.remove_type("!picoruby_test"))
    assert_equal("String", YAML.load_tags["!picoruby_test"])
    YAML.load_tags.delete("!picoruby_test")
    YAML.dump_tags.delete(String)
  end
end
