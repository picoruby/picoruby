class InstructionSequenceTest < Picotest::Test
  def test_compile_to_binary
    binary = PicoRubyVM::InstructionSequence.compile("1 + 2").to_binary
    assert_true(binary.is_a?(String))
    assert_true(0 < binary.size)
  end

  # a copy has the bytes of its own (issue #614)
  def test_dup_has_the_same_binary
    iseq = PicoRubyVM::InstructionSequence.compile("a = 1; a + 2")
    copy = iseq.dup
    assert_equal(iseq.to_binary, copy.to_binary)
  end

  def test_clone
    return unless Object.respond_to?(:clone)   # mruby/c has no clone
    iseq = PicoRubyVM::InstructionSequence.compile("3 * 4")
    assert_equal(iseq.to_binary, iseq.clone.to_binary)
  end

  def test_copy_after_the_original_is_gone
    expected = PicoRubyVM::InstructionSequence.compile("x = 5").to_binary
    copy = PicoRubyVM::InstructionSequence.compile("x = 5").dup
    GC.start if Object.const_defined?(:GC)
    assert_equal(expected, copy.to_binary)
  end
end
