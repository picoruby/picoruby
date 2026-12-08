class KeyboardMatrixTest < Picotest::Test
  # A copy would scan the same pins (issue #614)
  def test_keyboard_matrix_cannot_be_copied
    matrix = KeyboardMatrix.new([0, 1], [2, 3])
    matrix.debounce_ms = 7
    assert_raise(TypeError) { matrix.dup }
    assert_raise(TypeError) { matrix.clone } if matrix.respond_to?(:clone)
    assert_equal 7, matrix.debounce_ms
  end
end
