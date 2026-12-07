class VersionConstantsTest < Picotest::Test
  def test_ruby_release_date
    assert_true(Object.const_defined?(:RUBY_RELEASE_DATE))
    date = RUBY_RELEASE_DATE
    assert_equal(10, date.size)          # YYYY-MM-DD
    assert_equal("-", date[4])
    assert_equal("-", date[7])
    # the date RUBY_DESCRIPTION shows, as in CRuby
    assert_false(RUBY_DESCRIPTION.index("(#{date} ").nil?)
  end
end
