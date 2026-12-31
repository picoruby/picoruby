class RegexpSplitBlockTest < Picotest::Test
  def setup
    require 'regexp'
  end

  def pieces(str, *args)
    list = []
    answer = str.split(*args) { |piece| list << piece }
    # with a block, split answers the String itself
    answer << "!"
    assert_equal answer, str
    list
  end

  def test_split_yields_each_piece
    assert_equal ["a", "b"], pieces("a,b,,", /,/)
    assert_equal ["a", "b,c"], pieces("a,b,c", /,/, 2)
    assert_equal ["a", ",", "b"], pieces("a,b", /(,)/)
    assert_equal [], pieces("", /,/)
  end

  def test_split_with_a_string_yields_each_piece
    assert_equal ["a", "b"], pieces("a,b", ",")
    assert_equal ["a", "b"], pieces(" a b ")
  end

  def test_split_block_can_break
    assert_equal("a", "a,b".split(/,/) { |piece| break piece })
  end
end
