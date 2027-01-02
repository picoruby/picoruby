# The slots of globalThis.picorubyRefs are released: of a primitive at once,
# of a JS::Object when GC frees it.
class JSReferenceReleaseTest < Picotest::Test
  def setup
    JS.eval('globalThis.picotestMake = function() { return { n: 1 }; }')
    JS.eval('globalThis.picotestOnce = function(fn) { return fn({ n: 2 }); }')
    JS.eval('globalThis.picotestKeep = function(fn) { globalThis.picotestKept = fn; }')
    JS.eval('globalThis.picotestSame = function(a, b) { return a.o === b; }')
  end

  def live_refs
    GC.start
    JS.eval('Object.keys(globalThis.picorubyRefs).length')
  end

  # Let the scheduler run the consumer task until the block is satisfied, as in
  # js_sync_event_test.rb.
  def wait_until(limit = 200, &block)
    limit.times do
      return true if block.call
      JS.eval('Promise.resolve()').await
    end
    false
  end

  def test_primitive_results_leave_no_reference
    math = JS.global[:Math]
    before = live_refs
    500.times { math.max(1, 2) }
    assert_true(live_refs - before < 10)
  end

  def test_collected_objects_leave_no_reference
    before = live_refs
    500.times { JS.global.picotestMake }
    assert_true(live_refs - before < 10)
  end

  def test_blocks_leave_no_reference
    before = live_refs
    500.times { JS.global.picotestOnce { |o| o[:n] } }
    assert_true(live_refs - before < 10)
  end

  def test_blocks_leave_callbacks_after_javascript_gc
    JS.eval("process.getBuiltinModule('node:v8').setFlagsFromString('--expose-gc')")
    JS.eval("globalThis.picotestGC = process.getBuiltinModule('node:vm').runInNewContext('gc')")
    JS.global.picotestKeep { |v| v }
    before = JS::Object::CALLBACKS.size
    500.times { JS.global.picotestOnce { |o| o[:n] } }
    wait_until do
      JS.global.picotestGC
      sleep 0.01
      JS::Object::CALLBACKS.size - before < 10
    end
    assert_true(JS::Object::CALLBACKS.size - before < 10)
    assert_equal(1, JS.eval('globalThis.picotestKept(1)'))
  end

  def test_block_with_an_unsupported_argument_leaves_no_reference
    before = live_refs
    500.times do
      begin
        JS.global.picotestOnce(Object.new) { |o| o[:n] }
      rescue TypeError
      end
    end
    assert_true(live_refs - before < 10)
  end

  def test_to_a_leaves_no_reference
    obj = JS.global.picotestMake
    before = live_refs
    500.times { obj.to_a }
    assert_true(live_refs - before < 10)
  end

  def test_events_leave_no_reference
    JS.eval('globalThis.picotestTarget = new EventTarget()')
    count = 0
    id = JS.global[:picotestTarget].addEventListener('ping') { |_event| count += 1 }
    before = live_refs
    JS.eval("for (let i = 0; i < 500; i++) picotestTarget.dispatchEvent(new Event('ping'))")
    wait_until { count == 500 }
    assert_equal(500, count)
    assert_true(live_refs - before < 10)
  ensure
    JS::Object.removeEventListener(id)
  end

  def test_object_that_is_still_used_keeps_its_reference
    obj = JS.global.picotestMake
    500.times { JS.global.picotestMake }
    GC.start
    assert_equal(1, obj[:n])
  end

  def test_object_passed_in_a_hash_keeps_its_reference
    obj = JS.global.picotestMake
    JS.global.picotestOnce { |_o| { "o" => obj } }
    GC.start
    assert_equal(1, obj[:n])
  end

  def test_block_that_javascript_keeps_can_be_called_later
    JS.global.picotestKeep { |v| v.to_i + 1 }
    500.times { JS.global.picotestOnce { |o| o[:n] } }
    GC.start
    assert_equal(42, JS.eval('globalThis.picotestKept(41)'))
  end
end
