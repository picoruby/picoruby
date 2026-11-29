class AOTExternalTest < Picotest::Test
  def test_sum
    assert_equal(10, AOTExternal.sum([1, 2, 3, 4]))
    assert_equal(0, AOTExternal.sum([]))
  end

  def test_clamp
    assert_equal(0, AOTExternal.clamp(-5, 0, 10))
    assert_equal(10, AOTExternal.clamp(15, 0, 10))
    assert_equal(7, AOTExternal.clamp(7, 0, 10))
  end

  def test_label
    assert_equal("n=42", AOTExternal.label(42))
  end
end
