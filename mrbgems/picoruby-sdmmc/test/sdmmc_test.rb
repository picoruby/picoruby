class SDMMCTest < Picotest::Test
  def test_pins_and_width
    card = SDMMC.new(clk_pin: 1, cmd_pin: 2, d0_pin: 3)
    assert_equal 1, card.clk_pin
    assert_equal 2, card.cmd_pin
    assert_equal 3, card.d0_pin
    assert_equal(-1, card.d3_pin)
    assert_equal SDMMC::WIDTH_1BIT, card.width
  end

  # A copy would stand for the same card and pins (issue #614)
  def test_sdmmc_cannot_be_copied
    card = SDMMC.new(clk_pin: 1, cmd_pin: 2, d0_pin: 3)
    assert_raise(TypeError) { card.dup }
    assert_raise(TypeError) { card.clone } if card.respond_to?(:clone)
    assert_equal 1, card.clk_pin
  end
end
