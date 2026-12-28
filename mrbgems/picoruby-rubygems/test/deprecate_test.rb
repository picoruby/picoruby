class DeprecateTest < Picotest::Test
  class Old
    extend Gem::Deprecate

    attr_reader :warnings

    def warn(msg)
      @warnings = (@warnings || []) + [msg]
      nil
    end

    def greet(name, mark: ".")
      "hi #{name}#{mark}#{yield if block_given?}"
    end
    deprecate :greet, "hello", 2030, 4

    def gone = 1
    deprecate :gone, :none, 2030, 12

    class << self
      attr_reader :warned

      def warn(msg)
        @warned = msg
        nil
      end

      def make(x) = x

      extend Gem::Deprecate
      deprecate :make, "build", 2023, 4
    end
  end

  def test_calls_the_method
    o = Old.new
    assert_equal "hi a.", o.greet("a")
    assert_equal "hi a!?", o.greet("a", mark: "!") { "?" }
  end

  def test_warning
    o = Old.new
    o.greet("a"); at = "#{__FILE__}:#{__LINE__}."
    o.gone
    first = o.warnings[0]
    assert_equal 0, first.index("NOTE: DeprecateTest::Old#greet is deprecated; use hello instead. It will be removed on or after 2030-04.\nDeprecateTest::Old#greet called from ")
    assert_equal at, first[-at.size, at.size]
    assert_equal 0, o.warnings[1].index("NOTE: DeprecateTest::Old#gone is deprecated with no replacement. It will be removed on or after 2030-12.\n")
  end

  def test_singleton_method
    assert_equal 1, Old.make(1)
    assert_equal 0, Old.warned.index("NOTE: DeprecateTest::Old.make is deprecated; use build instead.")
  end

  def test_skip
    o = Old.new
    assert_equal false, Gem::Deprecate.skip
    r = Gem::Deprecate.skip_during { o.gone }
    assert_equal 1, r
    assert_nil o.warnings
    assert_equal false, Gem::Deprecate.skip
    Gem::Deprecate.skip = true
    o.gone
    Gem::Deprecate.skip = false
    assert_nil o.warnings
  end
end
