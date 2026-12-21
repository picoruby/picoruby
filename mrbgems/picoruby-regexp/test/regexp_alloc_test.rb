class RegexpAllocTest < Picotest::Test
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

  def test_rest_args_are_not_copied
    s = "GET /up"
    g = "GET"
    n = objects_per_call { s.start_with?(g) }
    return unless n
    assert_equal 0, n
    assert_equal 0, objects_per_call { s.index(g) }
    assert_equal 1, objects_per_call { s[1] }                # the result String
    assert_equal 2, objects_per_call { s["GET"] }            # the literal and the result
    assert_equal 1, objects_per_call { s.slice(0, 3) }       # the result
  end

  def test_frozen_subject_is_not_copied
    return unless RUBY_ENGINE == "mruby"   # mruby/c has no String#freeze
    s = "GET /up".freeze
    re = /GET (\S+)/
    s =~ re                              # the first match makes the scope's MatchData
    n = objects_per_call { s =~ re }
    return unless n
    assert_equal 0, n                    # refilled: no copy of the subject, no new MatchData
    s =~ re
    assert_true $~.string.equal?(s)
    assert_equal "/up", $1
  end

  def test_sub_with_string_replacement
    s = "GET /up"
    re = /GET (\S+)/
    x = "x"
    s.sub(re, x)                         # the first match makes the scope's MatchData
    n = objects_per_call { s.sub(re, x) }
    return unless n
    assert_equal 1, n                    # the result; the MatchData is refilled
  end
end
