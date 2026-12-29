# The expected values are CRuby's (strscan 3.1)
class StringScannerTest < Picotest::Test
  def test_scan_moves_the_pointer
    s = StringScanner.new("test string here")
    assert_equal("test", s.scan(/\w+/))
    assert_equal(4, s.pos)
    assert_equal("test", s.matched)
    assert_equal("", s.pre_match)
    assert_equal(" string here", s.post_match)
  end

  def test_scan_is_anchored_at_the_pointer
    s = StringScanner.new("test string")
    assert_nil(s.scan(/string/))
    assert_equal(0, s.pos)
    assert_nil(s.matched)
    assert_false(s.matched?)
    assert_nil(s[0])
    assert_nil(s.pre_match)
  end

  def test_skip_and_match_answer_the_size
    s = StringScanner.new("test string")
    assert_equal(4, s.skip(/\w+/))
    assert_equal(1, s.match?(/\s/))
    assert_equal(4, s.pos)
    assert_nil(s.match?(/\d/))
  end

  def test_check_does_not_move
    s = StringScanner.new("ab")
    assert_equal("a", s.check(/a/))
    assert_equal(0, s.pos)
    assert_equal("a", s.matched)
  end

  def test_scan_until
    s = StringScanner.new("test string here")
    s.skip(/\w+\s/)
    assert_equal("stri", s.scan_until(/i/))
    assert_equal("i", s.matched)
    assert_equal("test str", s.pre_match)
    assert_equal(9, s.pos)
  end

  def test_the_until_family
    s = StringScanner.new("test string here")
    s.pos = 9
    assert_equal("ng he", s.check_until(/e/))
    assert_equal(9, s.pos)
    assert_equal(5, s.skip_until(/e/))
    assert_equal(2, s.exist?(/e/))
    assert_equal(14, s.pos)
    assert_nil(s.scan_until(/x/))
  end

  def test_check_until_matched
    s = StringScanner.new("abc")
    assert_equal("abc", s.check_until(/c/))
    assert_equal("c", s.matched)
    assert_equal("ab", s.pre_match)
  end

  def test_search_full_and_scan_full
    s = StringScanner.new("a\nb")
    assert_equal("a\nb", s.search_full(/b/, false, true))
    assert_equal(0, s.pos)
    assert_equal(1, s.scan_full(/a/, true, false))
    assert_equal(1, s.pos)
  end

  def test_rest
    s = StringScanner.new("test string")
    s.pos = 9
    assert_equal("ng", s.rest)
    assert_equal(2, s.rest_size)
    assert_true(s.rest?)
    s.terminate
    assert_equal("", s.rest)
    assert_true(s.eos?)
    assert_false(s.rest?)
  end

  def test_at_the_end
    s = StringScanner.new("ab")
    s.terminate
    assert_equal("", s.scan(/x*/))
    assert_nil(s.getch)
    assert_nil(s.get_byte)
    assert_nil(s.scan_byte)
  end

  def test_empty_match
    s = StringScanner.new("ab")
    assert_equal("", s.scan(//))
    assert_equal("", s.matched)
    assert_true(s.matched?)
    assert_equal(0, s.pos)
  end

  def test_groups
    s = StringScanner.new("Fri Dec 12 1975 14:39")
    assert_equal("Fri Dec 12 ", s.scan(/(?<wday>\w+) (?<month>\w+) (?<day>\d+) /))
    assert_equal("Fri", s[1])
    assert_equal("Dec", s[:month])
    assert_equal("12", s["day"])
    assert_nil(s[9])
    assert_equal(4, s.size)
    assert_equal(["Fri", "Dec", "12"], s.captures)
    assert_equal(["Fri Dec 12 ", "12", nil, "Dec"], s.values_at(0, -1, 5, 2))
    assert_equal({"wday" => "Fri", "month" => "Dec", "day" => "12"}, s.named_captures)
    assert_equal(11, s.matched_size)
  end

  def test_unknown_group_name
    s = StringScanner.new("Fri")
    s.scan(/(?<wday>\w+)/)
    assert_raise(IndexError) { s[:nope] }
  end

  def test_group_that_did_not_take_part
    s = StringScanner.new("a")
    s.scan(/(a)(b)?/)
    assert_equal(["a", nil], s.captures)
  end

  def test_anchors_at_the_pointer
    s = StringScanner.new("abc")
    s.pos = 1
    assert_equal("b", s.scan(/^b/))
    s.pos = 1
    assert_equal("b", s.scan(/\Ab/))
    s.pos = 1
    assert_nil(s.scan(/(?<=a)b/))
    s.pos = 1
    assert_false(s.bol?)
  end

  def test_fixed_anchor
    s = StringScanner.new("abc", fixed_anchor: true)
    assert_true(s.fixed_anchor?)
    s.pos = 1
    assert_nil(s.scan(/^b/))
    assert_nil(s.scan(/\Ab/))
    assert_equal("b", s.scan(/(?<=a)b/))
    assert_false(StringScanner.new("abc").fixed_anchor?)
  end

  def test_beginning_of_line
    s = StringScanner.new("a\nb")
    assert_true(s.beginning_of_line?)
    s.pos = 2
    assert_true(s.bol?)
  end

  def test_multibyte
    s = StringScanner.new("日本語abc")
    assert_equal("日", s.getch)
    assert_equal(3, s.pos)
    assert_equal(1, s.charpos)
    assert_equal("本語", s.scan(/\S+?(?=a)/))
    assert_equal(9, s.pos)
    assert_equal(3, s.charpos)
  end

  def test_bytes
    s = StringScanner.new("abc")
    assert_equal("a", s.get_byte)
    assert_equal("bc", s.peek(2))
    assert_equal("bc", s.peek(10))
    assert_equal(98, s.peek_byte)
    assert_equal(98, s.scan_byte)
    assert_equal("b", s.matched)
    assert_equal(2, s.pos)
    assert_raise(ArgumentError) { s.peek(-1) }
  end

  def test_getch_is_a_match
    s = StringScanner.new("abc")
    s.pos = 1
    assert_equal("b", s.getch)
    assert_equal("a", s.pre_match)
    assert_equal("c", s.post_match)
    assert_equal("b", s[0])
    assert_nil(s[1])
    assert_equal(1, s.size)
    assert_equal([], s.captures)
  end

  def test_pos_assignment
    s = StringScanner.new("abc")
    s.pos = -1
    assert_equal(2, s.pos)
    s.pointer = 1
    assert_equal(1, s.pointer)
    assert_raise(RangeError) { s.pos = 4 }
    assert_raise(RangeError) { s.pos = -4 }
  end

  def test_string_pattern
    s = StringScanner.new("foo bar")
    assert_equal("foo", s.scan("foo"))
    assert_equal("foo", s.matched)
    assert_equal("foo", s[0])
    assert_equal("foo", s[-1])
    assert_nil(s[1])
    assert_equal(1, s.size)
    assert_equal([], s.captures)
    assert_equal({}, s.named_captures)
    assert_equal(["foo", nil], s.values_at(0, 1))
    assert_raise(IndexError) { s[:x] }
    assert_nil(s.scan("bar"))
  end

  def test_string_pattern_until
    s = StringScanner.new("foo bar bar")
    s.skip("foo")
    assert_equal(" bar", s.scan_until("ar"))
    assert_equal("ar", s.matched)
    assert_equal("foo b", s.pre_match)
    assert_equal(" b", s.check_until("b"))
    assert_equal(" b", s.check_until("b"))
    assert_nil(s.scan_until("a.b"))
  end

  def test_a_pattern_of_another_class
    assert_raise(TypeError) { StringScanner.new("a").scan(1) }
  end

  def test_unscan
    s = StringScanner.new("abc")
    s.scan(/a/)
    s.scan(/b/)
    assert_equal(s, s.unscan)
    assert_equal(1, s.pos)
    assert_raise(StringScanner::Error) { s.unscan }
    s.scan(/x/)
    assert_raise(StringScanner::Error) { s.unscan }
  end

  def test_reset_and_terminate_forget_the_match
    s = StringScanner.new("ab")
    s.scan(/a/)
    s.terminate
    assert_nil(s.matched)
    s.reset
    assert_equal(0, s.pos)
  end

  def test_string_assignment_and_concat
    s = StringScanner.new("a\nb")
    s.scan(/a/)
    s << "c"
    assert_equal("a\nbc", s.string)
    assert_equal(1, s.pos)
    s.string = "xy"
    assert_equal(0, s.pos)
    assert_nil(s.matched)
    assert_equal("x", s.scan(/x/))
  end

  def test_scan_integer
    assert_equal(-12, StringScanner.new("-12_3x").scan_integer)
    assert_equal(255, StringScanner.new("0xff").scan_integer(base: 16))
    assert_equal(-255, StringScanner.new("-0xFF").scan_integer(base: 16))
    s = StringScanner.new("x")
    assert_nil(s.scan_integer)
    assert_equal(0, s.pos)
    assert_raise(ArgumentError) { StringScanner.new("1").scan_integer(base: 8) }
  end

  def test_inspect
    assert_equal('#<StringScanner 0/10 @ "01234...">', StringScanner.new("0123456789").inspect)
    s = StringScanner.new("0123456789abcdef")
    s.pos = 8
    assert_equal('#<StringScanner 8/16 "...34567" @ "89abc...">', s.inspect)
    s = StringScanner.new("abcdef")
    s.pos = 3
    assert_equal('#<StringScanner 3/6 "abc" @ "def">', s.inspect)
    s.terminate
    assert_equal("#<StringScanner fin>", s.inspect)
  end

  def test_error_class
    assert_true(StringScanner::Error.new.is_a?(StandardError))
  end

  def test_a_long_scan_stays_at_the_pointer
    # each scan tries the pointer only, so this stays linear
    s = StringScanner.new("ab" * 2000)
    n = 0
    while s.scan(/ab/)
      n += 1
    end
    assert_equal(2000, n)
    assert_true(s.eos?)
  end

  def test_string_pattern_in_binary_data
    s = StringScanner.new("DATA\xE3\r\n--x--")
    assert_equal(10, s.skip_until("\r\n--x"))
    assert_equal("\r\n--x", s.matched)
    s = StringScanner.new("ab\xFFcd\xF0\xFF")
    assert_equal("ab\xFF", s.scan_until("\xFF"))
    assert_equal(4, s.exist?("\xF0\xFF"))
  end

  def test_string_pattern_changed_by_the_caller
    s = StringScanner.new("a,b;c")
    q = "," + ""
    assert_equal("a,", s.scan_until(q))
    q.replace(";")
    assert_equal("b;", s.scan_until(q))
  end

  def test_getch_on_a_broken_character
    assert_equal("\xE3", StringScanner.new("\xE3ab").getch)
    assert_equal("\xF8", StringScanner.new("\xF8abcd").getch)
    assert_equal("\xE3", StringScanner.new("\xE3\x81").getch)
    assert_equal("\xC0", StringScanner.new("\xC0\x80").getch)
    assert_equal("\xE0", StringScanner.new("\xE0\x80\x80").getch)
    assert_equal("\xF0\x9F\x98\x80", StringScanner.new("\xF0\x9F\x98\x80").getch)
    s = StringScanner.new("\xE3ab")
    s.getch
    assert_equal("a", s.getch)
  end

  def test_getch_on_a_binary_string
    skip "mruby/c has no binary String" if femtoruby?
    assert_equal(1, StringScanner.new("\xE3\x81\x82".b).getch.bytesize)
  end

  def test_a_string_is_needed
    assert_raise(TypeError) { StringScanner.new(nil) }
    assert_raise(TypeError) { StringScanner.new(1) }
    assert_raise(TypeError) { StringScanner.new("a").string = nil }
  end

  def test_named_captures_after_a_failed_match
    s = StringScanner.new("ab")
    s.scan(/(?<x>z)/)
    assert_equal({"x" => nil}, s.named_captures)
    s.scan(/(?<x>a)/)
    s.scan(/(?<y>z)/)
    assert_equal({"y" => nil}, s.named_captures)
    s.scan("q")
    assert_equal({}, s.named_captures)
    s.scan(/(?<x>z)/)
    s.getch
    assert_equal({}, s.named_captures)
    s.scan(/(?<x>z)/)
    s.reset
    assert_equal({}, s.named_captures)
  end

  def test_rest_size_past_the_end
    str = "abcd"
    s = StringScanner.new(str)
    s.pos = 3
    str.replace("a")
    assert_equal(0, s.rest_size)
    assert_equal("", s.rest)
    assert_true(s.eos?)
  end
end
