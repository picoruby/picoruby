# These tests came from picoruby-wasm, which had a Regexp over the
# JavaScript RegExp before it took picoruby-regexp.
class RegexpFromWasmTest < Picotest::Test
  def test_gsub_with_string_pattern_treats_pattern_as_literal
    assert_equal("axb", "a.b".gsub(".", "x"))
    assert_equal("a.b", "a.b".gsub("z", "x"))
    assert_equal("axb", "a[b".gsub("[", "x"))
  end

  def test_sub_with_string_pattern_treats_pattern_as_literal
    assert_equal("axb.c", "a.b.c".sub(".", "x"))
    assert_equal("a.b.c", "a.b.c".sub("z", "x"))
    assert_equal("axb", "a[b".sub("[", "x"))
  end

  def test_gsub_with_hash_replacement
    assert_equal("&lt;x&gt;", "<x>".gsub(/[<>]/, { "<" => "&lt;", ">" => "&gt;" }))
    assert_equal("Ax>", "<x>".gsub("<", { "<" => "A" }))
    assert_equal("ac", "abc".gsub(/[ab]/, { "a" => "a" }))
  end

  def test_sub_with_hash_replacement
    assert_equal("&lt;x>", "<x>".sub(/[<>]/, { "<" => "&lt;", ">" => "&gt;" }))
    assert_equal("Ax>", "<x>".sub("<", { "<" => "A" }))
  end

  # mruby/c has no default block of a Hash
  def test_gsub_hash_default_block_raises_when_receiver_is_modified
    return if RUBY_ENGINE == "mruby/c"
    source = "ab" * 1_000
    replacements = Hash.new do |_hash, _key|
      source.replace("x" * 100_000)
      "z"
    end

    assert_raise(RuntimeError) do
      source.gsub(/./, replacements)
    end
  end

  def test_gsub_block_raises_when_receiver_is_modified
    source = "ab" * 1_000

    assert_raise(RuntimeError) do
      source.gsub(/./) do
        source.replace("x" * 100_000)
        "z"
      end
    end
  end

  # The engine reads the subject in full, past an embedded NUL.
  def test_match_after_embedded_nul
    assert_equal(2, /b/ =~ "a\x00b")
    assert_equal(true, "a\x00b".match?(/b/))
  end

  # Matched text keeps its byte length, past an embedded NUL.
  def test_matched_text_keeps_embedded_nul
    md = "xa\x00by".match(/(a.b)/)
    assert_equal("a\x00b", md[0])
    assert_equal(["a\x00b", "a\x00b"], md.to_a)
    assert_equal(["a\x00b"], md.captures)
    assert_equal("a\x00b", md.to_s)
    assert_equal("x3y", "xa\x00by".gsub(/a.b/) { |m| m.size.to_s })
    assert_equal("x<a\x00b>y", "xa\x00by".sub(/a.b/, '<\0>'))
  end

  # The engine reads the pattern in full, past an embedded NUL.
  def test_pattern_keeps_embedded_nul
    assert_equal(1, Regexp.new("a\x00b") =~ "xa\x00b")
    assert_nil(Regexp.new("a\x00b") =~ "xa")
    assert_equal("x", "xa\x00b".match("a\x00b").pre_match)
  end

  # The source keeps its byte length, past an embedded NUL. CRuby
  # spells the NUL as \x00 in to_s and inspect; picoruby-regexp keeps
  # the byte.
  def test_source_keeps_embedded_nul
    re = Regexp.new("a\x00b")
    assert_equal("a\x00b", re.source)
    assert_equal("(?-mix:a\x00b)", re.to_s)
    assert_equal("/a\x00b/", re.inspect)
  end

  # Only the MatchData refers to the string and the Regexp after this
  def match_of_temporaries(i)
    Regexp.new("b#{i}c").match("a long enough string to be on the heap: ab#{i}cd")
  end

  def test_match_data_keeps_its_string_and_regexp_through_gc
    matches = []
    i = 0
    while i < 50
      matches << match_of_temporaries(i)
      i += 1
    end
    GC.start
    # Take the slots and the memory that a wrong GC released
    filler = []
    i = 0
    while i < 2000
      filler << "filler filler filler filler filler filler #{i}"
      i += 1
    end
    wrong = 0
    i = 0
    while i < 50
      md = matches[i]
      ok = md.string == "a long enough string to be on the heap: ab#{i}cd" &&
        md.regexp.is_a?(Regexp) && md.regexp.source == "b#{i}c" &&
        md.post_match == "d"
      wrong += 1 unless ok
      i += 1
    end
    assert_equal(0, wrong)
  end

  # A copy matches as the original does (issue #614). mruby/c has no
  # clone.
  def test_regexp_dup_and_clone
    re = Regexp.new("a(b+)", "i")
    copies = [re.dup]
    copies << re.clone unless RUBY_ENGINE == "mruby/c"
    copies.each do |copy|
      assert_equal(1, copy =~ "xABB")
      assert_equal("ABB", copy.match("xABB")[0])
      assert_equal("a(b+)", copy.source)
      assert_equal(re.options, copy.options)
    end
  end

  # A copy holds the same match (issue #614). mruby/c has no clone.
  def test_match_data_dup_and_clone
    md = /(\w+)@(\w+)/.match("mail: me@host.")
    copies = [md.dup]
    copies << md.clone unless RUBY_ENGINE == "mruby/c"
    copies.each do |copy|
      assert_equal("me@host", copy[0])
      assert_equal("host", copy[2])
      assert_equal(["me", "host"], copy.captures)
      assert_equal("mail: ", copy.pre_match)
      assert_equal(".", copy.post_match)
      assert_equal(6, copy.begin(0))
      assert_equal("mail: me@host.", copy.string)
    end
  end
end
