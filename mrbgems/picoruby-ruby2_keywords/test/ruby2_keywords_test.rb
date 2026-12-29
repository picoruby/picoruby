# The expected values come from CRuby 4.0.10, where they agree.
class Ruby2KeywordsTest < Picotest::Test
  class Target
    def pos(*a)
      a
    end

    def kw(a, b: 0)
      [a, b]
    end
  end

  class Forwarder
    def initialize(target)
      @target = target
    end

    ruby2_keywords def method_missing(m, *args, &block)
      @target.__send__(m, *args, &block)
    end

    def respond_to_missing?(m, include_private = false)
      true
    end
  end

  # the form delegate.rb uses: ruby2_keywords def ... returns nil
  def test_module_ruby2_keywords
    assert_equal [1, 2], Forwarder.new(Target.new).pos(1, 2)
    assert_nil(Class.new { def x(*a) = a; break ruby2_keywords(:x) })
  end

  # a name with no method raises, as in CRuby
  def test_module_ruby2_keywords_undefined
    assert_raise(NameError) { Class.new { ruby2_keywords(:nothing) } }
  end

  # ruby2_keywords is private, as in CRuby
  def test_module_ruby2_keywords_is_private
    assert_true Module.private_method_defined?(:ruby2_keywords)
  end

  # Proc#ruby2_keywords returns the receiver
  def test_proc_ruby2_keywords
    pr = lambda { |*args| args }
    assert_equal pr, pr.ruby2_keywords
    assert_equal [1, 2], pr.ruby2_keywords.call(1, 2)
  end

  # no mark: keywords through *args arrive as a positional Hash
  def test_keywords_stay_positional
    assert_equal [1, {b: 2}], Forwarder.new(Target.new).pos(1, b: 2)
  end
end
