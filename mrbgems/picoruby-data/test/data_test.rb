class DataTest < Picotest::Test

  def setup
    require 'data'
  end

  # ---- Data.define ----

  def test_define_returns_object
    klass = Data.define(:x, :y)
    assert_not_nil klass
  end

  def test_define_with_string_members
    klass = Data.define("x", "y")
    obj = klass.new(1, 2)
    assert_equal 1, obj.x
    assert_equal 2, obj.y
  end

  # ---- .new (positional) ----

  def test_new_positional
    _Point = Data.define(:x, :y)
    p = _Point.new(3, 4)
    assert_equal 3, p.x
    assert_equal 4, p.y
  end

  def test_new_wrong_arity_raises
    klass = Data.define(:a, :b)
    assert_raise(ArgumentError) { klass.new(1) }
  end

  # ---- member accessors ----

  def test_member_access
    _Color = Data.define(:r, :g, :b)
    c = _Color.new(255, 128, 0)
    assert_equal 255, c.r
    assert_equal 128, c.g
    assert_equal 0,   c.b
  end

  def test_unknown_member_raises
    klass = Data.define(:x)
    obj = klass.new(1)
    assert_raise(NoMethodError) { obj.z }
  end

  # ---- .members (class method) ----

  def test_class_members
    klass = Data.define(:name, :age)
    m = klass.members
    assert_equal 2,     m.size
    assert_equal :name, m[0]
    assert_equal :age,  m[1]
  end

  # ---- #members (instance method) ----

  def test_instance_members
    klass = Data.define(:x, :y)
    obj = klass.new(10, 20)
    m = obj.members
    assert_equal 2,  m.size
    assert_equal :x, m[0]
    assert_equal :y, m[1]
  end

  # ---- #to_h ----

  def test_to_h
    klass = Data.define(:name, :score)
    obj = klass.new("Alice", 99)
    h = obj.to_h
    assert_equal "Alice", h[:name]
    assert_equal 99,      h[:score]
  end

  # ---- #is_a? ----

  def test_is_a_data
    klass = Data.define(:x)
    obj = klass.new(1)
    assert_true obj.is_a?(Data)
  end

  def test_is_a_object
    obj = Data.define(:x).new(1)
    assert_true obj.is_a?(Object)
  end

  def test_is_a_own_definition
    klass = Data.define(:x)
    obj = klass.new(1)
    assert_true obj.is_a?(klass)
  end

  def test_is_a_other_definition
    klass = Data.define(:x)
    other = Data.define(:x)
    obj = klass.new(1)
    assert_false obj.is_a?(other)
  end

  def test_is_a_unrelated_object
    obj = Data.define(:x).new(1)
    assert_false obj.is_a?(Object.new)
  end

  def test_is_a_definition_made_after_own_definition_is_released
    # The test holds no reference to the definition of obj. No definition
    # made later may match obj, whatever address it gets.
    obj = instance_of_temporary_definition
    others = []
    16.times { others << Data.define(:val) }
    matched = 0
    others.each { |other| matched += 1 if obj.is_a?(other) }
    assert_equal 0, matched
  end

  # ---- an instance does not need a reference to its definition ----

  def test_instance_outlives_definition_reference
    obj = instance_of_temporary_definition
    garbage = []
    8.times { |i| garbage << Data.define("member_#{i}") }
    assert_equal 1, obj.val
    assert_equal [:val], obj.members
    assert_equal 1, obj.to_h[:val]
  end

  # ---- #dup (issue #614) ----

  def test_instance_dup
    klass = Data.define(:x, :y)
    obj = klass.new(1, "two")
    copy = obj.dup
    assert_equal 1, copy.x
    assert_equal "two", copy.y
    assert_equal [:x, :y], copy.members
    assert_true copy.is_a?(klass)
  end

  def test_instance_dup_outlives_the_original
    copy = Data.define(:val).new("v" + "1").dup
    garbage = []
    8.times { |i| garbage << Data.define("member_#{i}").new(i) }
    assert_equal "v1", copy.val
    assert_equal({val: "v1"}, copy.to_h)
  end

  def test_definition_dup
    klass = Data.define(:a, "b")
    copy = klass.dup
    assert_equal [:a, :b], copy.members
    obj = copy.new(1, 2)
    assert_equal 2, obj.b
    assert_true obj.is_a?(copy)
    assert_false obj.is_a?(klass)
  end

  def test_definition_dup_outlives_the_original
    copy = Data.define(:val).dup
    garbage = []
    8.times { |i| garbage << Data.define("member_#{i}") }
    assert_equal [:val], copy.members
    assert_equal 3, copy.new(3).val
  end

  def test_dup_of_data_itself
    assert_equal Data, Data.dup
  end

  # ---- methods of the wrong receiver ----

  def test_new_on_instance_raises
    obj = Data.define(:x).new(1)
    assert_raise(NoMethodError) { obj.new(1) }
  end

  def test_define_on_definition_raises
    klass = Data.define(:x)
    assert_raise(NoMethodError) { klass.define(:y) }
  end

  # ---- #inspect ----

  def test_inspect
    obj = Data.define(:x).new(1)
    assert_equal "#<data>", obj.inspect
  end

  # ---- multiple independent subclasses ----

  def test_two_subclasses_are_independent
    _A = Data.define(:val)
    _B = Data.define(:val)
    a = _A.new(1)
    b = _B.new(2)
    assert_equal 1, a.val
    assert_equal 2, b.val
  end

#  # ---- Data.new raises ----
#
#  def test_data_new_raises
#    assert_raise(NoMethodError) { Data.new }
#  end

  # ---- Data.members raises ----

  def test_data_members_raises
    assert_raise(NoMethodError) { Data.members }
  end

  # ---- values of various types ----

  def test_member_with_string_value
    klass = Data.define(:label)
    obj = klass.new("hello")
    assert_equal "hello", obj.label
  end

  def test_member_with_nil_value
    klass = Data.define(:optional)
    obj = klass.new(nil)
    assert_nil obj.optional
  end

  def test_member_with_symbol_value
    klass = Data.define(:kind)
    obj = klass.new(:foo)
    assert_equal :foo, obj.kind
  end

  # ---- Data.define argument check ----

  def test_define_with_invalid_member_raises
    assert_raise(TypeError) { Data.define(:x, 1) }
  end

  def test_define_keeps_name_of_released_string
    # No symbol of this name exists before Data.define makes it.
    name = "runtime_" + "member"
    klass = Data.define(name)
    name = nil
    garbage = []
    8.times { |i| garbage << "garbage_string_#{i}" }
    assert_equal "runtime_member", klass.members[0].to_s
  end

  # ---- returned collections are copies ----

  def test_to_h_returns_copy
    klass = Data.define(:name)
    obj = klass.new("Alice")
    h = obj.to_h
    h[:name] = "Bob"
    assert_equal "Alice", obj.name
    assert_equal "Alice", obj.to_h[:name]
  end

  def test_class_members_returns_copy
    klass = Data.define(:x)
    klass.members << :y
    assert_equal [:x], klass.members
    assert_equal 1, klass.new(1).x
  end

  # ---- reference counting ----

  def test_to_h_remains_valid_after_returned_hashes_are_released
    klass = Data.define(:name, :score)
    obj = klass.new("Alice", 99)
    3.times do
      h = obj.to_h
      assert_equal "Alice", h[:name]
      assert_equal 99, h[:score]
      h = nil
    end
    assert_equal "Alice", obj.name
    assert_equal 99, obj.score
  end

  def test_class_members_remain_valid_after_returned_arrays_are_released
    klass = Data.define(:name, :score)
    3.times do
      members = klass.members
      assert_equal [:name, :score], members
      members = nil
    end
    obj = klass.new("Alice", 99)
    assert_equal "Alice", obj.name
    assert_equal 99, obj.score
  end

  def test_instances_release_members
    klass = Data.define(:value)
    before, after = memory_around { discard_instances(klass) }
    assert_equal before, after
  end

  def test_returned_collections_release_memory
    klass = Data.define(:value)
    obj = klass.new('payload')
    before, after = memory_around { discard_collections(klass, obj) }
    assert_equal before, after
  end

  def test_definitions_release_memory
    keys = []
    32.times { |i| keys << "member_#{i}".to_sym }
    before, after = memory_around { discard_definitions(keys) }
    assert_equal before, after
  end

  def instance_of_temporary_definition
    Data.define(:val).new(1)
  end

  # The used size before and after one more round of the block, once the
  # block has run until two rounds in a row leave the same size (at most 5
  # rounds). The size counts whole allocator blocks, so the heap the
  # earlier tests left (their order depends on the host Ruby) moves it by
  # a few bytes on the first rounds even with no leak. A leak grows it
  # every round and never settles. Both sizes are taken here, in the same
  # frame, so the block and this method's registers count in both. Call
  # PicoRubyVM.memory_statistics directly: a call to a Ruby helper method
  # allocates a call frame, and the allocator can put that frame in a block
  # with a few bytes of unsplit slack.
  def memory_around
    require 'picorubyvm'
    last = nil
    before = nil
    round = 0
    while round < 5
      yield
      before = PicoRubyVM.memory_statistics[:used]
      break if before == last
      last = before
      round += 1
    end
    yield
    [before, PicoRubyVM.memory_statistics[:used]]
  end

  def discard_instances(klass)
    100.times do
      obj = klass.new('payload')
      obj = nil
    end
    nil
  end

  def discard_collections(klass, obj)
    100.times do
      obj.to_h
      klass.members
    end
    nil
  end

  def discard_definitions(keys)
    20.times do
      klass = Data.define(*keys)
      klass = nil
    end
    nil
  end

end
