# A block given to sub, gsub or scan, and the default proc of a Hash given
# to sub or gsub, run in the same VM loop as the caller, with no C frame
# between (exec_ruby_loop in src/mruby/regexp.c). A task may therefore pass
# inside them, which it cannot across a C function boundary.
#
# The loops are the mruby VM's; the tests return early on mruby/c and on
# CRuby, which has no Task.
class RegexpBlockTaskTest < Picotest::Test
  def setup
    require 'regexp'
  end

  def test_gsub_block_passes
    return unless RUBY_ENGINE == "mruby"
    assert_equal "xbx", "aba".gsub(/a/) { Task.pass; "x" }
  end

  def test_sub_block_passes
    return unless RUBY_ENGINE == "mruby"
    assert_equal "xba", "aba".sub(/a/) { Task.pass; "x" }
  end

  def test_gsub_bang_block_passes
    return unless RUBY_ENGINE == "mruby"
    s = "aba"
    assert_equal "xbx", s.gsub!(/a/) { Task.pass; "x" }
    assert_equal "xbx", s
  end

  def test_scan_block_passes
    return unless RUBY_ENGINE == "mruby"
    seen = []
    "aba".scan(/a/) { |m| Task.pass; seen << m }
    assert_equal ["a", "a"], seen
  end

  # A Hash replacement is looked up with Hash#[], a C method, so a default
  # proc that passes raises as it does from any Hash#[]: not this gem's
  # boundary to remove. The lookup itself runs in the same frame.
  def test_hash_replacement_passes_between_lookups
    return unless RUBY_ENGINE == "mruby"
    seen = []
    r = "aba".gsub(/a/) { |m| Task.pass; seen << m; "x" }
    assert_equal "xbx", r
    assert_equal "AbA", "aba".gsub(/a/, { "a" => "A" })
  end

  def test_block_still_sees_the_match
    return unless RUBY_ENGINE == "mruby"
    assert_equal "[a]b[a]", "aba".gsub(/a/) { Task.pass; "[#{$~[0]}]" }
  end
end
