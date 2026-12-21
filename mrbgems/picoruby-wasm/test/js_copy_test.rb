# dup and clone of the objects that stand for a JavaScript object
# (issue #614)
class JSCopyTest < Picotest::Test
  # A copy would share the connection. The fake socket never connects, so
  # the test needs no server.
  def test_websocket_cannot_be_copied
    JS.eval(<<~JS)
      globalThis.__realWebSocket = globalThis.WebSocket;
      globalThis.WebSocket = class { constructor(url) { this.readyState = 0; } };
    JS
    ws = JS::WebSocket.new("ws://127.0.0.1/")
    assert_raise(TypeError) { ws.dup }
    assert_raise(TypeError) { ws.clone }
    assert_equal(JS::WebSocket::CONNECTING, ws.ready_state)
  ensure
    JS.eval("globalThis.WebSocket = globalThis.__realWebSocket")
  end

  # JS::Object is a BasicObject: clone goes to JavaScript, where a
  # Response, a Request and others have a method of that name
  def test_js_object_clone_calls_the_javascript_method
    obj = JS.eval("({ clone() { return 'from js'; } })")
    assert_equal("from js", obj.clone.to_s)
  end
end
