class RegexpReuseTest < Picotest::Test
  def setup
    require 'regexp'
  end

  # objects one evaluation of the block allocates, as GC.stat[:live] counts
  # them with the GC held, over 100 iterations after one warm-up call (the
  # scope's $~ slot and the like are made once) and net of what GC.stat
  # itself allocates. A total that is not a multiple of 100 comes back as
  # is, so it fails an equality. nil where the build cannot count.
  def objects_per_call
    return nil unless RUBY_ENGINE == "mruby" && GC.respond_to?(:stat)
    yield
    GC.disable
    begin
      base = GC.stat[:live]
      per_stat = GC.stat[:live] - base
      before = GC.stat[:live]
      i = 0
      while i < 100
        yield
        i += 1
      end
      n = GC.stat[:live] - before - per_stat
    ensure
      GC.enable
    end
    n % 100 == 0 ? n / 100 : n
  end

  def test_match_op_reuses_the_scope_match_data
    s = "GET /up"
    re = /GET (\S+)/
    x = "x"
    s =~ re                       # the first match allocates
    n = objects_per_call { s =~ re }
    return unless n
    assert_equal 0, n
    assert_equal 0, objects_per_call { re === s }
    assert_equal 0, objects_per_call { s.index(re) }
    assert_equal 1, objects_per_call { s[re] }           # the result String
    assert_equal 1, objects_per_call { s.sub(re, x) }    # the result String
    assert_equal 0, objects_per_call { s.start_with?(re) }
  end

  def test_a_seen_match_data_is_left_alone
    "abc" =~ /(b)/
    m = $~
    "xyz" =~ /(y)/
    assert_equal "b", m[1]
    assert_equal "y", $1
    assert_false m.equal?($~) if RUBY_ENGINE == "mruby"   # mruby/c has no equal?
  end

  def test_last_match_and_match_expose
    "abc" =~ /(b)/
    m = Regexp.last_match
    "xyz" =~ /(y)/
    assert_equal "b", m[1]
    m2 = "abc".match(/(b)/)
    "xyz" =~ /(y)/
    assert_equal "b", m2[1]
    m3 = /(b)/.match("abc")
    "xyz" =~ /(y)/
    assert_equal "b", m3[1]
    m4 = :abc.match(/(b)/)
    "xyz" =~ /(y)/
    assert_equal "b", m4[1]
  end

  def helper_that_matches
    "zz" =~ /(z)/
    $1
  end

  def test_a_called_method_does_not_refill_the_caller
    "abc" =~ /(b)/
    kept = $~
    assert_equal "z", helper_that_matches
    assert_equal "b", kept[1]
    # on mruby/c $~ is one global for the program, so the helper's match is the caller's too
    assert_equal "b", $1 if RUBY_ENGINE == "mruby"
  end

  def test_dup_is_independent
    "abc" =~ /(b)/
    copy = $~.dup
    "xyz" =~ /(y)/
    assert_equal "b", copy[1]
  end

  def test_assigned_match_data_is_left_alone
    "abc" =~ /(b)/
    kept = $~
    "xyz" =~ /(y)/
    $~ = kept
    "pqr" =~ /(q)/
    assert_equal "b", kept[1]
    assert_equal "q", $1
  end

  def test_group_count_changes_between_matches
    "abc" =~ /b/
    "abc" =~ /(a)(b)(c)/
    assert_equal "c", $3
    "abc" =~ /b/
    assert_equal "b", $&
    assert_nil $1
  end

  # __smatch (StringScanner) hands its MatchData out without publishing $~:
  # it must not refill the scope's MatchData, which still backs $1
  def test_smatch_does_not_refill_the_scope
    return unless RUBY_ENGINE == "mruby"
    "abc".index(/(b)/)
    md = /(y)/.__smatch("xyz", 1, true, false)
    assert_equal "y", md[1]
    assert_equal "b", $1
  end

  # the earlier subject copy is reused for the same bytes only when the
  # encoding flag agrees too: MatchData#string keeps the subject's kind
  def test_refill_keeps_the_subject_encoding
    return unless RUBY_ENGINE == "mruby"
    "abc" =~ /b/
    "abc".b =~ /b/
    assert_true $~.string.__binary?
    "abc" =~ /b/
    assert_false $~.string.__binary?
  end

  def test_sub_block_sees_each_match
    out = "a1b2".gsub(/\d/) { |d| (d.to_i + 1).to_s + $&.to_s }
    assert_equal "a21b32", out
  end
end
