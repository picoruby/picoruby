# A promise settles outside the VM: JS calls a C function that makes the
# Ruby value and resumes the waiting task. An exception in that function
# had no handler, and the VM aborted. The task now gets the exception.
#
# The test build keeps a String length limit (MRB_STR_LENGTH_MAX in
# build_config/picoruby-wasm-test.rb) so that a test reaches the failure
# with a small allocation. The browser builds have no limit.
class JSResumeErrorTest < Picotest::Test
  # Past the limit of the test build (16 MiB).
  OVER_LIMIT = 17_000_000

  def setup
    JS.eval("globalThis.picorubyBigString = function(n) { return 'a'.repeat(n); }")
    JS.eval("globalThis.picorubyBigResponse = function(n) { return new Response(new Uint8Array(n)); }")
    JS.eval("globalThis.picorubyBigPromise = function(n) { return Promise.resolve('a'.repeat(n)); }")
    JS.eval("globalThis.picorubyBigRejection = function(n) { return Promise.reject(new Error('a'.repeat(n))); }")
  end

  def test_to_binary_past_the_limit_raises_in_the_task
    error = rescued_error { JS.global.picorubyBigResponse(OVER_LIMIT).to_binary }

    assert_equal(ArgumentError, error.class)
    assert_equal(true, error.message.include?("string too long"))
  end

  def test_await_of_a_string_past_the_limit_raises_in_the_task
    error = rescued_error { JS.global.picorubyBigPromise(OVER_LIMIT).await }

    assert_equal(ArgumentError, error.class)
    assert_equal(true, error.message.include?("string too long"))
  end

  def test_rejection_message_past_the_limit_raises_in_the_task
    error = rescued_error { JS.global.picorubyBigRejection(OVER_LIMIT).await }

    assert_equal(ArgumentError, error.class)
    assert_equal(true, error.message.include?("string too long"))
  end

  def test_vm_keeps_running_after_a_failed_resume
    rescued_error { JS.global.picorubyBigResponse(OVER_LIMIT).to_binary }
    rescued_error { JS.global.picorubyBigPromise(OVER_LIMIT).await }

    assert_equal(3, JS.global.picorubyBigResponse(3).to_binary.bytesize)
    assert_equal("aaa", JS.global.picorubyBigPromise(3).await)
    assert_equal({}, $promise_errors)
    assert_equal({}, $promise_responses)
  end

  # 1 MiB was the limit of every wasm build.
  def test_string_of_two_megabytes_crosses_the_bridge
    size = 2 * 1024 * 1024

    assert_equal(size, JS.global.picorubyBigResponse(size).to_binary.bytesize)
    assert_equal(size, JS.global.picorubyBigPromise(size).await.bytesize)
    assert_equal(size, JS.global.picorubyBigString(size).bytesize)
    assert_equal(size, ("a" * size).bytesize)
  end

  private

  def rescued_error(&block)
    block.call
    raise 'expected exception was not raised'
  rescue => e
    e
  end
end
