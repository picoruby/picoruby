class RegexpLiteralCacheTest < Picotest::Test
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

  # the cache takes a Regexp of src: it is on, and src fits its byte limit
  def cached?(src)
    0 < Regexp.__cache_size && Regexp.new(src).__footprint <= Regexp.__cache_max_bytes
  end

  # the cache is on and leaves a Regexp of src out for its size
  def too_large?(src)
    0 < Regexp.__cache_size && Regexp.__cache_max_bytes < Regexp.new(src).__footprint
  end

  def literal
    /G(\w)/
  end

  def test_a_literal_is_one_object_per_source
    return unless RUBY_ENGINE == "mruby"
    return unless cached?("G(\\w)")   # the build's limits leave it out
    assert_true literal.equal?(literal)
    assert_true literal.frozen?
    assert_true Regexp.compile("G(\\w)").equal?(literal)
    n = objects_per_call { /G(\w)/ }
    assert_equal 1, n if n          # the source String the compiler emits
  end

  def test_new_is_fresh_and_unfrozen
    return unless RUBY_ENGINE == "mruby"   # mruby/c has no equal?
    a = Regexp.new("ab")
    b = Regexp.new("ab")
    assert_false a.equal?(b)
    assert_false a.frozen?
    assert_false a.equal?(/ab/)
    assert_equal 0, (a =~ "ab")
  end

  def test_options_and_binary_flag_separate_entries
    return unless RUBY_ENGINE == "mruby"
    assert_false (/ab/).equal?(/ab/i)
    assert_false (/ab/).equal?(/ab/n)
    assert_false Regexp.compile("ab").equal?(Regexp.compile("ab".b))
    assert_false Regexp.compile("ab", Regexp::FIXEDENCODING).equal?(Regexp.compile("ab".b))
    assert_equal 0, (/ab/i =~ "AB")
    assert_nil(/ab/ =~ "AB")
  end

  def test_cached_regexp_still_works_and_survives_gc
    return unless RUBY_ENGINE == "mruby"
    return unless cached?("G(\\w)")   # the build's limits leave it out
    re = literal
    GC.start
    assert_equal "x", literal.match("Gx")[1]
    assert_true re.equal?(literal)
  end

  def test_eviction_keeps_the_newest
    return unless RUBY_ENGINE == "mruby"
    size = Regexp.__cache_size
    return unless cached?("evict0")
    first = Regexp.compile("evict0")
    i = 1
    while i <= size
      Regexp.compile("evict#{i}")
      i += 1
    end
    GC.start
    assert_false first.equal?(Regexp.compile("evict0"))   # evicted: a new object
    newest = "evict#{size}"
    assert_true Regexp.compile(newest).equal?(Regexp.compile(newest))
    assert_equal 0, (Regexp.compile("evict0") =~ "evict0")
    assert_equal 0, (first =~ "evict0")
  end

  def test_a_frozen_literal_cannot_take_an_ivar
    return unless RUBY_ENGINE == "mruby"
    return unless cached?("G(\\w)")   # the build's limits leave it out
    assert_raise(FrozenError) { literal.instance_variable_set(:@x, 1) }
  end

  def test_initialize_copy_cannot_change_a_literal
    return unless RUBY_ENGINE == "mruby"
    return unless cached?("G(\\w)")   # the build's limits leave it out
    other = Regexp.new("zz")
    assert_raise(FrozenError) { literal.send(:initialize_copy, other) }
    assert_equal 0, (literal =~ "Gx")
    assert_nil(literal =~ "zz")
  end

  def test_an_alias_of_compile_answers_the_literal
    return unless RUBY_ENGINE == "mruby"
    return unless cached?("G(\\w)")   # the build's limits leave it out
    Regexp.singleton_class.send(:alias_method, :compile_by_alias, :compile)
    assert_true Regexp.compile_by_alias("G(\\w)").equal?(literal)
  end

  # a pattern whose program and scratch are larger than the cache takes
  def big_pattern(tag = "")
    words = []
    i = 0
    while i < 200
      words << "w#{i}x#{tag}"
      i += 1
    end
    words.join("|")   # 1,000 to 1,600 bytes: tens of KB of program and scratch
  end

  def test_a_large_regexp_is_frozen_but_not_cached
    return unless RUBY_ENGINE == "mruby"
    return unless too_large?(big_pattern)   # the build's limits take it in
    src = big_pattern
    a = Regexp.compile(src)
    b = Regexp.compile(src)
    assert_true a.frozen?
    assert_false a.equal?(b)
    assert_equal 0, (a =~ "w199x")
  end

  def test_a_large_regexp_does_not_evict
    return unless RUBY_ENGINE == "mruby"
    return unless too_large?(big_pattern)   # the build's limits take it in
    return unless cached?("G(\\w)")
    kept = literal
    i = 0
    while i <= Regexp.__cache_size
      Regexp.compile(big_pattern(i.to_s))   # distinct: each would take a slot
      i += 1
    end
    assert_true kept.equal?(literal)
  end

  def test_cache_max_bytes_is_reported
    return unless RUBY_ENGINE == "mruby"
    assert_true Regexp.__cache_max_bytes > 0
    assert_true Regexp.new("a").__footprint > 0
    assert_true Regexp.new("a").__footprint < Regexp.new("a|b|c").__footprint
  end
end
