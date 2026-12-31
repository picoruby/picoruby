class JsonTest < Picotest::Test
  def setup
    skip "Not supported on FemtoRuby" if femtoruby?
  end

  def test_parse
    assert_equal({"a" => 1, "b" => "hello"}, JSON.parse('{"a":1,"b":"hello"}'))
    assert_equal([1, "two", true, nil], JSON.parse('[1, "two", true, null]'))
    assert_equal({"nested" => {"key" => "value"}}, JSON.parse('{"nested":{"key":"value"}}'))
    assert_equal([{"a" => 1}, {"b" => 2}], JSON.parse('[{"a":1},{"b":2}]'))
  end

  def test_generate
    assert_equal('{"a":1,"b":"hello"}', JSON.generate({a: 1, b: "hello"}))
    assert_equal('[1,"two",true,null]', JSON.generate([1, "two", true, nil]))
    assert_equal('{"nested":{"key":"value"}}', JSON.generate({nested: {key: "value"}}))
  end

  def test_digger
    json = '{"user":{"name":"Taro","age":30},"posts":[{"title":"Post 1","body":"..."},{"title":"Post 2","body":"..."}]}'
    digger = JSON::Digger.new(json)
    assert_equal("Taro", digger.dig("user", "name").parse)
    digger = JSON::Digger.new(json)
    assert_equal(30, digger.dig("user", "age").parse)
    digger = JSON::Digger.new(json)
    assert_equal("Post 2", digger.dig("posts", 1, "title").parse)
  end

  def test_digger_array_index
    assert_equal(2, JSON::Digger.new('[1,2]').dig(1).parse)
    assert_equal(2, JSON::Digger.new('[1 , 2]').dig(1).parse)
    assert_equal(1, JSON::Digger.new('[ 1 ,2 ]').dig(0).parse)
    assert_raise(JSON::DiggerError) { JSON::Digger.new('[1,2]').dig(2) }
    assert_raise(JSON::DiggerError) { JSON::Digger.new('[]').dig(0) }
    assert_raise(JSON::DiggerError) { JSON::Digger.new('[[1,2]]').dig(0, 2) }
    assert_equal(7, JSON::Digger.new('[false , 7]').dig(1).parse)
    assert_equal("b", JSON::Digger.new("[\n\t\"a\"\r\n,\n\"b\"\n]").dig(1).parse)
  end

  def test_digger_whitespace_in_object
    assert_equal(2, JSON::Digger.new('{"a":{ },"b":2}').dig("b").parse)
    assert_equal(2, JSON::Digger.new('{ "a" : [ ] , "b" : 2 }').dig("b").parse)
    assert_equal(1, JSON::Digger.new("{\n\"a\"\n:\n1\n}").dig("a").parse)
  end

  def test_digger_array_after_nested_array_in_object
    assert_equal(2, JSON::Digger.new('[{"a":[1]},2]').dig(1).parse)
    assert_equal(3, JSON::Digger.new('[{"a":[1]},{ },3]').dig(2).parse)
    assert_equal("x", JSON::Digger.new('{"a":{"b":[1,2]},"c":"x"}').dig("c").parse)
  end

  def test_digger_number_with_signed_exponent
    assert_equal(150.0, JSON::Digger.new('{"a":1.5e+2}').dig("a").parse)
    assert_equal(2, JSON::Digger.new('{"a":1.5e+2,"b":2}').dig("b").parse)
    assert_equal(2, JSON::Digger.new('[1.5E-2,2]').dig(1).parse)
  end

  def test_parse_with_escaped_characters
    assert_equal('"', JSON.parse('"\\""'))
    assert_equal('\\', JSON.parse('"\\\\"'))
    assert_equal('/', JSON.parse('"\\/"'))
    assert_equal("\b", JSON.parse('"\\b"'))
    assert_equal("\f", JSON.parse('"\\f"'))
    assert_equal("\n", JSON.parse('"\\n"'))
    assert_equal("\r", JSON.parse('"\\r"'))
    assert_equal("\t", JSON.parse('"\\t"'))
  end

  def test_generate_with_special_characters
    assert_equal('"\\"hello\\""', JSON.generate('"hello"'))
    assert_equal('"\\\\"', JSON.generate('\\'))
    assert_equal('"\\b"', JSON.generate("\b"))
    assert_equal('"\\f"', JSON.generate("\f"))
    assert_equal('"\\n"', JSON.generate("\n"))
    assert_equal('"\\r"', JSON.generate("\r"))
    assert_equal('"\\t"', JSON.generate("\t"))
  end

  def test_parse_number_after_multibyte
    # Regression: parse_integer/parse_float must index by character, not byte.
    # A multibyte character earlier in the string makes the character index
    # diverge from the byte index, which previously corrupted every number
    # parsed after it (e.g. message ids collapsing to duplicate garbage values).
    assert_equal([1, 2, 3],
      JSON.parse('[{"id":1,"n":"a"},{"id":2,"n":"b"},{"id":3,"n":"c"}]').map { |m| m["id"] })
    assert_equal([1, 2, 3],
      JSON.parse('[{"id":1,"n":"マン"},{"id":2,"n":"b"},{"id":3,"n":"c"}]').map { |m| m["id"] })
    # Multibyte UTF-8 bytes directly in the source string (not \u escaped).
    assert_equal([1, 2, 3],
      JSON.parse('[{"id":1,"n":"マン"},{"id":2,"n":"x"},{"id":3,"n":"y"}]').map { |m| m["id"] })
    # Nested objects with a multibyte value, mirroring real ActionCable payloads.
    nested = '[{"id":1,"u":{"n":"L-chikaマン"}},{"id":2,"u":{"n":"x"}},{"id":3,"u":{"n":"y"}}]'
    assert_equal([1, 2, 3], JSON.parse(nested).map { |m| m["id"] })
    # Floats and negatives after a multibyte character must also stay correct.
    assert_equal({"name" => "日本", "lat" => 35.5, "offset" => -7},
      JSON.parse('{"name":"日本","lat":35.5,"offset":-7}'))
  end

  # A \u escape gives text, so the string counts characters, not bytes
  def test_parse_unicode_escape_gives_text
    assert_equal 1, JSON.parse('["\\u3042"]')[0].size
    assert_equal 3, JSON.parse('["a\\u3042b"]')[0].size
    assert_equal 1, JSON.parse('["\\ud83d\\ude00"]')[0].size
    assert_equal "あ", JSON.parse('["\\u3042"]')[0]
  end

  def test_generate_nested_json_string
    # Test for ActionCable-like nested JSON
    inner = JSON.generate({channel: "ChatChannel", room: "lobby"})
    outer = JSON.generate({command: "subscribe", identifier: inner})
    # Should be valid JSON
    parsed = JSON.parse(outer)
    assert_equal("subscribe", parsed["command"])
    # identifier should be a JSON string that can be parsed again
    identifier_parsed = JSON.parse(parsed["identifier"])
    assert_equal("ChatChannel", identifier_parsed["channel"])
    assert_equal("lobby", identifier_parsed["room"])
  end

  # ---- the CRuby API ----

  def test_parse_symbolize_names
    assert_equal({a: 1, b: {c: [2]}}, JSON.parse('{"a":1,"b":{"c":[2]}}', symbolize_names: true))
    assert_equal({"a" => 1}, JSON.parse('{"a":1}', symbolize_names: false))
    assert_equal({"a" => 1}, JSON.parse('{"a":1}', max_nesting: 10, allow_nan: true))
  end

  def test_parse_errors
    assert_raise(JSON::ParserError) { JSON.parse('{"a":') }
    assert_raise(TypeError) { JSON.parse(nil) }
  end

  def test_load_and_dump
    assert_equal({"a" => 1}, JSON.load('{"a":1}'))
    assert_nil(JSON.load(nil))
    assert_nil(JSON.load(""))
    assert_equal('{"a":1}', JSON.dump({"a" => 1}))
    assert_equal('[1,2]', JSON[[1, 2]])
    assert_equal([1, 2], JSON['[1,2]'])
  end

  def test_pretty_generate
    expected = "{\n  \"a\": 1,\n  \"b\": [\n    1,\n    2\n  ],\n  \"c\": {}\n}"
    assert_equal(expected, JSON.pretty_generate({"a" => 1, "b" => [1, 2], "c" => {}}))
    assert_equal("[]", JSON.pretty_generate([]))
  end

  def test_generate_with_options
    assert_equal('{"a": 1}', JSON.generate({"a" => 1}, space: " "))
    state = JSON::State.new(indent: "\t", object_nl: "\n")
    assert_equal("{\n\t\"a\":1\n}", JSON.generate({"a" => 1}, state))
    assert_equal("{\n\t\"a\":1\n}", state.generate({"a" => 1}))
    assert_true(JSON::State.from_state(state).equal?(state))
    assert_equal(" ", JSON::State.from_state(space: " ").space)
  end

  def test_to_json
    assert_equal('{"a":[1,"x",null,true]}', {"a" => [1, "x", nil, true]}.to_json)
    assert_equal('"str"', "str".to_json)
    assert_equal('1', 1.to_json)
    assert_equal('null', nil.to_json)
    assert_equal('"sym"', :sym.to_json)
  end

  def test_own_to_json_is_used
    klass = Class.new do
      def to_json(*) = '{"custom":true}'
    end
    assert_equal('[{"custom":true}]', JSON.generate([klass.new]))
  end

  # to_json comes from JSON::GeneratorMethods included into Object, as in
  # the json library, so a module a library includes into Object, Hash,
  # Array and the others afterwards is found first.
  def test_a_module_included_later_overrides_to_json
    assert_equal(JSON::GeneratorMethods, Object.instance_method(:to_json).owner) if Object.respond_to?(:instance_method)
    mod = Module.new do
      def to_json(*) = '"mine"'
    end
    [Object, Hash, Array, String, Integer, Float, TrueClass, FalseClass, NilClass].each do |klass|
      klass.include(mod)
    end
    assert_equal('"mine"', Object.new.to_json)
    assert_equal('"mine"', {}.to_json)
    assert_equal('"mine"', [].to_json)
    assert_equal('"mine"', "s".to_json)
    assert_equal('"mine"', 1.to_json)
    assert_equal('"mine"', 1.5.to_json)
    assert_equal('"mine"', true.to_json)
    assert_equal('"mine"', false.to_json)
    assert_equal('"mine"', nil.to_json)
  ensure
    mod.remove_method(:to_json)
  end

  def test_object_is_written_as_its_to_s
    obj = Object.new
    assert_equal("[#{JSON.generate(obj.to_s)}]", JSON.generate([obj]))
    assert_equal(JSON.generate(obj.to_s), obj.to_json)
  end

  def test_own_to_json_goes_on_from_the_depth
    klass = Class.new do
      def to_json(state = nil, *) = JSON.generate({"d" => state.depth}, state)
    end
    state = JSON::State.new(indent: "  ", object_nl: "\n", array_nl: "\n")
    assert_equal("[\n  [\n    {\n      \"d\":2\n    }\n  ]\n]", JSON.generate([[klass.new]], state))
    assert_equal(0, state.depth)
  end

  def test_own_to_json_gets_a_state_without_options
    klass = Class.new do
      def to_json(state = nil, *) = JSON.generate({"d" => state.depth}, state)
    end
    assert_equal('[[{"d":2}]]', JSON.generate([[klass.new]]))
  end

  def test_fragment
    assert_equal('[{"raw":1}]', JSON.generate([JSON::Fragment.new('{"raw":1}')]))
  end

  def test_float_special_values
    assert_raise(JSON::GeneratorError) { JSON.generate([0.0 / 0.0]) }
    assert_equal('[NaN,Infinity,-Infinity]', JSON.generate([0.0 / 0.0, 1.0 / 0.0, -1.0 / 0.0], allow_nan: true))
  end

  def test_generate_string_escapes
    assert_equal('"a\\"b\\\\c\\n\\u0001"', JSON.generate("a\"b\\c\n\u0001"))
    assert_equal('"日本語"', JSON.generate("日本語"))
    assert_equal('"a\\/b"', JSON.generate("a/b", script_safe: true))
    assert_equal('"a\\u2028b\\u2029c"', JSON.generate("a\u2028b\u2029c", script_safe: true))
    assert_equal("\"a\u2028b\"", JSON.generate("a\u2028b"))
    assert_equal('"a/b"', JSON.generate("a/b"))
  end

  def test_nesting_error
    deep = []
    cur = deep
    120.times { nxt = []; cur << nxt; cur = nxt }
    assert_raise(JSON::NestingError) { JSON.generate(deep) }
    assert_equal(true, JSON.generate(deep, max_nesting: 0).start_with?("[[["))
  end
end

# What is not JSON raises ParserError
class JsonMalformedTest < Picotest::Test
  def assert_malformed(sources)
    i = 0
    while i < sources.size
      source = sources[i]
      error = begin
        JSON.parse(source)
        nil
      rescue JSON::ParserError => e
        e
      end
      assert_equal([source, false], [source, error.nil?])
      i += 1
    end
  end

  def test_cut_short
    assert_malformed(['', ' ', '[', '[1', '[1,', '{', '{"a"', '{"a":', '{"a":1', '{"a":1,', '"abc', 'tru', 'nul', 'fals'])
  end

  def test_punctuation
    assert_malformed(['[1 2]', '[1,]', '{"a" 1}', '{"a":1,}', '{a:1}', '{1:2}'])
  end

  def test_text_after_the_value
    assert_malformed(['[1]x', '[1]]', '1 2', '{} {}', 'nullx'])
    assert_equal([1], JSON.parse(" [1] \n"))
  end

  def test_numbers
    assert_malformed(['-', '-a', '01', '-01', '1.', '[1.]', '1.e5', '1e', '1e+', '+1', '.5'])
    assert_equal([0, -10, 100], JSON.parse('[0, -10, 100]'))
  end

  def test_strings
    assert_malformed(["\"a\nb\"", "\"a\tb\"", "\"\0\"", '"\ud800"', '"\ud800\u0041"', '"\ud800x"', '"\udc00"'])
    # FemtoRuby has no Array#pack without a gem for it
    assert_equal("\u{1F600}", JSON.parse('"\ud83d\ude00"')) unless femtoruby?
  end
end

# A Float is the one its text names, to the last bit
class JsonParseFloatTest < Picotest::Test
  def test_parse_float
    assert_equal(0.123, JSON.parse('0.123'))
    assert_equal(3.14159, JSON.parse('3.14159'))
    assert_equal(-2.5, JSON.parse('-2.5'))
    assert_equal([100.0, 0.015, 1.0e23], JSON.parse('[1E+2, 1.5e-2, 1e23]'))
  end
end

class JsonAsciiOnlyTest < Picotest::Test
  def test_ascii_only
    assert_equal('"a\\u3042\\ud83d\\ude00b"', JSON.generate("a\u3042\u{1F600}b", ascii_only: true))
    assert_equal('{"\\u00e9":["\\u07ff\\u0800"]}', JSON.generate({"\u00e9" => ["\u07ff\u0800"]}, ascii_only: true))
    assert_equal('"\\uffff\\ud800\\udc00\\udbff\\udfff"', JSON.generate("\u{FFFF}\u{10000}\u{10FFFF}", ascii_only: true))
    assert_equal('"a\\"\\n\\u0001/"', JSON.generate("a\"\n\u0001/", ascii_only: true))
    assert_equal('"\\u2028\\/\\u3042"', JSON.generate("\u2028/\u3042", ascii_only: true, script_safe: true))
  end

  def test_without_ascii_only
    assert_equal("\"\u3042\"", JSON.generate("\u3042"))
    assert_equal("\"\u3042\"", JSON.generate("\u3042", ascii_only: false))
  end

  def test_ascii_only_reads_back
    skip "Not supported on FemtoRuby" if femtoruby?
    text = "caf\u00e9 \u65e5\u672c \u{1F600}"
    assert_equal(text, JSON.parse(JSON.generate([text], ascii_only: true))[0])
  end
end

class JsonMalformedUtf8Test < Picotest::Test
  # A lone byte, a cut sequence, an overlong one, a surrogate, and a code
  # past U+10FFFF
  MALFORMED = ["\xFF", "\x80", "\xC3", "a\xE3\x81", "\xE3a\x81", "\xE3\x81a", "\xF0\x9F\x98", "\xF0\x9F\x98a",
               "\xC0\x80", "\xC1\xBF", "\xE0\x9F\xBF", "\xF0\x8F\xBF\xBF", "\xED\xA0\x80", "\xED\xBF\xBF",
               "\xF4\x90\x80\x80", "\xF8\x88\x80\x80\x80"]

  # A VM built without UTF-8 has no such method, or one that is always true
  def skip_without_utf8
    str = "\xFF"
    skip "no UTF-8 on this VM" if !str.respond_to?(:valid_encoding?) || str.valid_encoding?
  end

  def test_ascii_only_malformed
    MALFORMED.each do |str|
      assert_raise(JSON::GeneratorError) { JSON.generate(str, ascii_only: true) }
    end
  end

  def test_generate_malformed
    skip_without_utf8
    MALFORMED.each do |str|
      assert_raise(JSON::GeneratorError) { JSON.generate(str) }
      assert_raise(JSON::GeneratorError) { JSON.generate({str => 1}) }
    end
    assert_raise(JSON::GeneratorError) { JSON.dump(["\xFF"]) }
  end

  # Not marked as UTF-8, but it may be
  def test_generate_binary
    skip_without_utf8
    skip "no force_encoding on this VM" unless "".respond_to?(:force_encoding)
    str = "\u3042".dup.force_encoding("ASCII-8BIT")
    assert_equal("\"\u3042\"", JSON.generate(str))
    assert_equal("ASCII-8BIT", str.encoding.to_s)
    assert_raise(JSON::GeneratorError) { JSON.generate("\xFF".dup.force_encoding("ASCII-8BIT")) }
  end

  def test_generate_wellformed
    ["\u0080", "\u07ff", "\u0800", "\ud7ff", "\ue000", "\uffff", "\u{10000}", "\u{10ffff}", "a\u00e9b\u3042\u{1f600}c"].each do |str|
      assert_equal('"' + str + '"', JSON.generate(str))
    end
    assert_equal("\"\u3042\\n\u3044\"", JSON.generate("\u3042\n\u3044"))
  end
end

# Generating a Float works on both VMs
class JsonFloatTest < Picotest::Test
  def test_generate_float
    assert_equal('[1.5]', JSON.generate([1.5]))
    assert_raise(JSON::GeneratorError) { JSON.generate([0.0 / 0.0]) }
    assert_raise(JSON::GeneratorError) { JSON.generate([1.0 / 0.0]) }
    assert_equal('[NaN,Infinity,-Infinity]', JSON.generate([0.0 / 0.0, 1.0 / 0.0, -1.0 / 0.0], allow_nan: true))
  end
end

class JsonNanTest < Picotest::Test
  SOURCE = '{"a":NaN,"b":[Infinity, -Infinity ,-1]}'

  def assert_special_values(hash)
    assert_true(hash["a"] != hash["a"])
    assert_equal([1.0 / 0.0, -1.0 / 0.0, -1], hash["b"])
  end

  def test_parse_allow_nan
    assert_special_values(JSON.parse(SOURCE, allow_nan: true))
    assert_equal(-1.0 / 0.0, JSON.parse('-Infinity', allow_nan: true))
  end

  def test_parse_refuses_nan
    ['NaN', 'Infinity', '-Infinity', '[1,NaN]'].each do |source|
      assert_raise(JSON::ParserError) { JSON.parse(source) }
      assert_raise(JSON::ParserError) { JSON.parse(source, allow_nan: false) }
      assert_raise(JSON::ParserError) { JSON.parse!(source, allow_nan: false) }
      assert_raise(JSON::ParserError) { JSON.load(source, nil, allow_nan: false) }
    end
  end

  def test_parse_other_spellings
    ['Nan', 'Inf', '-Inf', '-NaN', '+Infinity', 'NaNa', '-Infinity1', '{NaN:1}'].each do |source|
      assert_raise(JSON::ParserError) { JSON.parse(source, allow_nan: true) }
    end
  end

  def test_load_and_dump_nan
    assert_special_values(JSON.parse!(SOURCE))
    assert_special_values(JSON.load(SOURCE))
    text = JSON.dump({"a" => 0.0 / 0.0, "b" => [1.0 / 0.0, -1.0 / 0.0, -1]})
    assert_equal('{"a":NaN,"b":[Infinity,-Infinity,-1]}', text)
    assert_special_values(JSON.load(text))
  end
end

class JsonParseOptionsTest < Picotest::Test
  def test_allow_trailing_comma
    assert_equal([1], JSON.parse('[1,]', allow_trailing_comma: true))
    assert_equal([[1], {"a" => {"b" => 2}}], JSON.parse('[[1 , ],{"a":{"b":2,} , }, ]', allow_trailing_comma: true))
    assert_equal([1, 2], JSON.parse('[1,2]', allow_trailing_comma: true))
    assert_equal([1], JSON.parse!('[1,]', allow_trailing_comma: true))
    assert_equal([1], JSON.load('[1,]', nil, allow_trailing_comma: true))
  end

  def test_allow_trailing_comma_takes_one_after_an_element
    ['[,]', '{,}', '[1,,]', '{"a":1,,}', '[1,', '[1,}', '{"a":1,]'].each do |source|
      assert_raise(JSON::ParserError) { JSON.parse(source, allow_trailing_comma: true) }
    end
  end

  def test_trailing_comma_is_refused_by_default
    ['[1,]', '{"a":1,}', '[1 , ]'].each do |source|
      assert_raise(JSON::ParserError) { JSON.parse(source) }
      assert_raise(JSON::ParserError) { JSON.parse(source, allow_trailing_comma: false) }
    end
  end

  def test_freeze
    source = '["a",{"b":["c\\n"]},[],{},1,1.5,null,true]'
    expected = ["a", {"b" => ["c\n"]}, [], {}, 1, 1.5, nil, true]
    value = JSON.parse(source, freeze: true)
    assert_equal(expected, value)
    skip "no freeze on this VM" unless value.respond_to?(:freeze)
    [value, value[0], value[1], value[1]["b"], value[1]["b"][0], value[2], value[3]].each do |part|
      assert_true(part.frozen?)
    end
    assert_true(JSON.parse('"a"', freeze: true).frozen?)
    assert_true(JSON.load('["a"]', nil, freeze: true)[0].frozen?)
  end

  def test_no_freeze_by_default
    [JSON.parse('["a"]'), JSON.parse('["a"]', freeze: false)].each do |value|
      value[0] << "b"
      value << 1
      assert_equal(["ab", 1], value)
    end
  end
end

class JsonLoadProcTest < Picotest::Test
  def test_called_with_each_value
    seen = []
    source = '{"a":[1,"x",null,true],"b":{"c":2.5},"d":[]}'
    result = JSON.load(source, Proc.new { |value| seen << value; value })
    assert_equal(JSON.parse(source), result)
    expected = [
      "a", 1, "x", nil, true, [1, "x", nil, true],
      "b", "c", 2.5, {"c" => 2.5},
      "d", [], result
    ]
    assert_equal(expected, seen)
  end

  def test_result_takes_the_place_of_the_value
    times = Proc.new { |value| value.is_a?(Integer) ? value * 10 : value }
    assert_equal([10, [20, 30], {"a" => 40}], JSON.load('[1,[2,3],{"a":4}]', times))
    bang = Proc.new { |value| value.is_a?(String) ? value + "!" : value }
    assert_equal({"a!" => ["b!"]}, JSON.load('{"a":["b"]}', bang))
    assert_equal(7, JSON.load('[1,[2]]', Proc.new { |value| 7 }))
    assert_nil(JSON.load('[1,[2]]', Proc.new { |value| nil }))
  end

  def test_nil_and_false
    drop = Proc.new { |value| value.is_a?(String) ? nil : value }
    assert_equal({nil => {nil => [1, nil]}}, JSON.load('{"a":{"b":[1,"c"]}}', drop))
    flip = Proc.new { |value| value == true ? false : value }
    assert_equal([false, {"a" => false}, 1], JSON.load('[true,{"a":true},1]', flip))
  end

  def test_empty_source
    [nil, "", "null"].each do |source|
      seen = []
      assert_equal(3, JSON.load(source, Proc.new { |value| seen << value; 3 }))
      assert_equal([nil], seen)
    end
  end

  def test_options
    seen = []
    JSON.load('{"a":1}', Proc.new { |value| seen << value; value }, symbolize_names: true)
    assert_equal([:a, 1, {a: 1}], seen)
    assert_equal({a: 1}, JSON.load('{"a":1}', symbolize_names: true))
  end

  def test_on_load
    increment = Proc.new { |value| value.is_a?(Integer) ? value + 1 : value }
    assert_equal([2, [3]], JSON.parse('[1,[2]]', on_load: increment))
    assert_equal([2], JSON.parse!('[1]', on_load: increment))
    assert_equal([1], JSON.parse('[1]', on_load: nil))
  end
end

class JsonParserNestingTest < Picotest::Test
  def nested(open, close, depth)
    open * depth + "1" + close * depth
  end

  def test_limit
    assert_equal([[1]], JSON.parse("[[1]]", max_nesting: 2))
    assert_raise(JSON::NestingError) { JSON.parse("[[[1]]]", max_nesting: 2) }
    assert_raise(JSON::NestingError) { JSON.parse('{"a":[{"b":1}]}', max_nesting: 2) }
    assert_equal([[1], [2], {"a" => 3}], JSON.parse('[[1],[2],{"a":3}]', max_nesting: 2))
    # an empty one is no level
    assert_equal([[], {}], JSON.parse("[[], { }]", max_nesting: 1))
  end

  def test_default_limit
    JSON.parse(nested("[", "]", 100))
    JSON.parse(nested('{"a":', "}", 100))
    assert_raise(JSON::NestingError) { JSON.parse(nested("[", "]", 101)) }
    assert_raise(JSON::NestingError) { JSON.parse(nested('{"a":', "}", 101)) }
    assert_raise(JSON::NestingError) { JSON.parse("[" * 5000) }
  end

  def test_no_limit
    source = nested("[", "]", 1000)
    docs = [JSON.parse(source, max_nesting: false), JSON.parse(source, max_nesting: 0),
            JSON.parse!(source), JSON.load(source)]
    docs.each do |doc|
      depth = 0
      while doc.is_a?(Array)
        doc = doc[0]
        depth += 1
      end
      assert_equal([1, 1000], [doc, depth])
    end
    assert_raise(JSON::NestingError) { JSON.load("[[1]]", nil, max_nesting: 1) }
  end

  def test_values_around_nested_ones
    assert_equal([1, [2, {"a" => [3], "b" => {}}, 4], [], 5],
                 JSON.parse('[1, [2, {"a": [3], "b": {}}, 4], [], 5]'))
    assert_equal({a: {b: [{c: nil}]}, d: false},
                 JSON.parse('{"a": {"b": [{"c": null}]}, "d": false}', symbolize_names: true))
    ["[1", "[1,", "[1,]", "[1 2]", "[[1]", "[1}", '{"a"', '{"a":', '{"a":1', '{"a":1,}',
     '{"a":1]', '{1:2}', '{"a" 1}', "[]]", "{}}"].each do |source|
      assert_raise(JSON::ParserError) { JSON.parse(source) }
    end
  end
end

# Kernel#JSON parses a String and generates for the rest
class JsonDumpTest < Picotest::Test
  class Output
    attr_reader :text

    def write(text)
      @text = text
    end
  end

  def test_limit
    assert_equal('[[1]]', JSON.dump([[1]], 2))
    assert_equal('[1]', JSON.dump([1], 1))
    assert_equal('[[1]]', JSON.dump([[1]], 0))
    assert_equal('[[1]]', JSON.dump([[1]], nil))
    assert_raise(JSON::NestingError) { JSON.dump([[1]], 1) }
    assert_raise(JSON::NestingError) { JSON.dump({"a" => {"b" => 1}}, 1) }
  end

  def test_io_and_limit
    out = Output.new
    assert_equal(out, JSON.dump([[1]], out))
    assert_equal('[[1]]', out.text)
    out = Output.new
    assert_equal(out, JSON.dump([[1]], out, 2))
    assert_equal('[[1]]', out.text)
    out = Output.new
    assert_raise(JSON::NestingError) { JSON.dump([[1]], out, 1) }
    assert_nil(out.text)
  end

  def test_limit_that_is_none
    assert_raise(ArgumentError) { JSON.dump([1], -1) }
    assert_raise(TypeError) { JSON.dump([1], "x") }
  end

  def test_options
    assert_equal('["\\u3042"]', JSON.dump(["あ"], ascii_only: true))
    assert_raise(JSON::NestingError) { JSON.dump([[1]], max_nesting: 1) }
    out = Output.new
    JSON.dump(["あ"], out, ascii_only: true)
    assert_equal('["\\u3042"]', out.text)
    assert_equal('[NaN]', JSON.dump([0.0 / 0.0], 1))
  end
end

class JsonKernelTest < Picotest::Test
  def test_parse
    assert_equal([1, {"a" => nil}], JSON('[1, {"a": null}]'))
    assert_equal({a: 1}, JSON('{"a": 1}', symbolize_names: true))
    assert_equal([1], JSON('[1]', nil))
    assert_raise(JSON::ParserError) { JSON('[x]') }
  end

  def test_generate
    assert_equal('[1,null]', JSON([1, nil]))
    assert_equal('{"a":1}', JSON({"a" => 1}))
    assert_equal('null', JSON(nil))
  end

  def test_constant
    assert_equal("[1]", JSON.generate([1]))
  end
end

# Apart from JsonTest, which mruby/c skips
class JsonCoderTest < Picotest::Test
  class CoderPoint
    def initialize(x)
      @x = x
    end

    def to_s
      "pt#{@x}"
    end

    def to_json(*)
      '"not in strict"'
    end
  end

  def test_strict
    assert_equal('{"a":["b",1,1.5,null,true,"c"]}', JSON.generate({a: ["b", 1, 1.5, nil, true, :c]}, strict: true))
    assert_equal('[{x}]', JSON.generate([JSON::Fragment.new("{x}")], strict: true))
    assert_raise(JSON::GeneratorError) { JSON.generate(CoderPoint.new(1), strict: true) }
    assert_raise(JSON::GeneratorError) { JSON.generate({1 => 2}, strict: true) }
    assert_equal('{"1":"not in strict"}', JSON.generate({1 => CoderPoint.new(1)}))
  end

  def test_coder_dump
    log = []
    coder = JSON::Coder.new do |object, is_key|
      log << [object.to_s, is_key]
      (is_key ? "K" : "V") + object.to_s
    end
    assert_equal('{"a":1,"b":[null,true,1.5,"s","sym"]}', coder.dump({a: 1, "b" => [nil, true, 1.5, "s", :sym]}))
    assert_equal([], log)
    assert_equal('"Vpt1"', coder.dump(CoderPoint.new(1)))
    assert_equal('{"Kpt1":"Vpt2","K3":4}', coder.dump({CoderPoint.new(1) => CoderPoint.new(2), 3 => 4}))
    assert_equal([["pt1", false], ["pt1", true], ["pt2", false], ["3", true]], log)
    assert_equal('[1]', coder.generate([1]))
    assert_equal('[{x}]', coder.dump([JSON::Fragment.new("{x}")]))
  end

  def test_coder_converts_what_the_block_returns
    coder = JSON::Coder.new do |object|
      object.is_a?(CoderPoint) ? {z: 1..2} : JSON::Fragment.new("[9]")
    end
    assert_equal('{"z":[9]}', coder.dump(CoderPoint.new(1)))
  end

  def test_coder_refuses_what_is_not_json
    message = nil
    begin
      JSON::Coder.new.dump(CoderPoint.new(1))
    rescue JSON::GeneratorError => e
      message = e.message
    end
    assert_equal("JsonCoderTest::CoderPoint not allowed in JSON", message)
    assert_raise(JSON::GeneratorError) { JSON::Coder.new.dump({1 => 1}) }
    assert_raise(JSON::GeneratorError) { JSON::Coder.new { |object| object }.dump(CoderPoint.new(1)) }
    assert_raise(JSON::GeneratorError) { JSON::Coder.new { |object| 12 }.dump({CoderPoint.new(1) => 1}) }
    assert_equal('{"ab":1}', JSON::Coder.new { |object| :ab }.dump({1 => 1}))
  end

  def test_coder_with_nan
    nan = 0.0 / 0.0
    assert_equal('["x"]', JSON::Coder.new { |object| "x" }.dump([nan]))
    assert_equal('[NaN]', JSON::Coder.new(allow_nan: true) { |object| "x" }.dump([nan]))
    assert_raise(JSON::GeneratorError) { JSON::Coder.new { |object| object }.dump([nan]) }
    assert_raise(JSON::GeneratorError) { JSON::Coder.new.dump([nan]) }
    # What comes for a NaN goes to the block again
    coder = JSON::Coder.new { |object| object.is_a?(Float) ? 1..2 : "range" }
    assert_equal('["range"]', coder.dump([nan]))
    coder = JSON::Coder.new { |object| object.is_a?(Float) ? "float" : nan }
    assert_equal('["float"]', coder.dump([1..2]))
    infinity = 1.0 / 0.0
    coder = JSON::Coder.new { |object| object == infinity ? -infinity : infinity }
    assert_raise(JSON::NestingError) { coder.dump(infinity) } unless femtoruby?
  end

  # An object of a subclass is not taken for the JSON value. mruby/c has no
  # subclass of a built-in class.
  def test_coder_with_a_subclass
    skip "no subclass of Hash on this VM" if femtoruby?
    coder = JSON::Coder.new { |object| object.size }
    assert_equal('[0]', coder.dump([Class.new(Hash).new]))
    fragment = Class.new(JSON::Fragment).new("123")
    assert_equal('"c"', JSON::Coder.new { |object| "c" }.dump(fragment))
    assert_raise(JSON::GeneratorError) { JSON::Coder.new.dump(fragment) }
  end

  # A key of a subclass of String is written as its to_s
  def test_key_of_a_string_subclass
    skip "no subclass of String on this VM" if femtoruby?
    key = Class.new(String) { def to_s = "converted" }.new("raw").freeze
    assert_equal('{"converted":2}', JSON::Coder.new { |object, is_key| key }.dump({1 => 2}))
    assert_equal('{"converted":2}', JSON::Coder.new.dump({key => 2}))
    assert_equal('{"converted":2}', JSON.generate({key => 2}))
  end

  def test_coder_options
    coder = JSON::Coder.new(object_nl: "\n", indent: "  ", space: " ", symbolize_names: true)
    assert_equal("{\n  \"a\": 1\n}", coder.dump({a: 1}))
    assert_equal({a: 1}, coder.load('{"a":1}'))
    assert_equal('"x"', JSON::Coder.new(as_json: Proc.new { |object, is_key| "x" }).dump(CoderPoint.new(1)))
  end

  def test_coder_keeps_its_options
    opts = {allow_nan: true}
    coder = JSON::Coder.new(opts)
    opts[:allow_nan] = false
    assert_equal('[Infinity]', coder.dump([1.0 / 0.0]))
    assert_equal([1.0 / 0.0], coder.load('[Infinity]'))
  end

  # A BasicObject answers neither class nor is_a?
  def test_coder_with_a_basic_object
    skip "no BasicObject on this VM" if femtoruby?
    object = BasicObject.new
    assert_equal('["ok"]', JSON::Coder.new { |value| "ok" }.dump([object]))
    assert_raise(JSON::GeneratorError) { JSON::Coder.new.dump([object]) }
    assert_raise(JSON::GeneratorError) { JSON::Coder.new { |value| object }.dump([1..2]) }
    assert_raise(JSON::GeneratorError) { JSON::Coder.new { |value| object }.dump({1 => 1}) }
  end

  def test_coder_load
    coder = JSON::Coder.new
    assert_equal({"a" => [1]}, coder.load('{"a":[1]}'))
    assert_equal([1], coder.parse('[1]'))
    assert_raise(JSON::ParserError) { coder.load('[NaN]') }
    assert_raise(JSON::ParserError) { coder.load('') }
    assert_raise(TypeError) { coder.load(nil) }
  end

  class CoderIO
    attr_reader :text

    def write(text)
      @text = text
    end
  end

  def test_coder_dump_to_an_io
    io = CoderIO.new
    assert_true(JSON::Coder.new.dump([1], io) == io)
    assert_equal('[1]', io.text)
  end

  # The depth is of one dump, not of the coder
  def test_coder_after_an_error
    coder = JSON::Coder.new(max_nesting: 2)
    coder.freeze if coder.respond_to?(:freeze)
    assert_raise(JSON::GeneratorError) { coder.dump([[CoderPoint.new(1)]]) }
    assert_raise(JSON::NestingError) { coder.dump([[[1]]]) }
    assert_equal('[[1]]', coder.dump([[1]]))
  end
end
