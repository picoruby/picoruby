#include <emscripten.h>

#include "mruby.h"
#include "mruby/presym.h"
#include "mruby/class.h"
#include "mruby/data.h"
#include "mruby/string.h"
#include "mruby/variable.h"
#include "mruby/hash.h"
#include "picoruby/nocopy.h"

#include "task.h"

#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

extern mrb_state *global_mrb;
extern void push_event_to_callback_queue(mrb_state *mrb, uintptr_t callback_id, mrb_value event);
extern void close_event_queue(mrb_state *mrb, uintptr_t callback_id);

typedef struct picorb_websocket {
  int ref_id;
} picorb_websocket;

static struct RClass *class_WebSocket;

static void
picorb_websocket_free(mrb_state *mrb, void *ptr)
{
  mrb_free(mrb, ptr);
}

static const struct mrb_data_type picorb_websocket_type = {
  "picorb_websocket", picorb_websocket_free
};

EM_JS(int, ws_new, (const char* url, int url_len), {
  try {
    const ws = new WebSocket(UTF8ToString(url, url_len, true));
    const refId = globalThis.picorubyRefs.push(ws) - 1;
    return refId;
  } catch(e) {
    console.error('WebSocket creation failed:', e);
    return -1;
  }
});

EM_JS(void, ws_send, (int ref_id, const char* data, int data_len), {
  try {
    const ws = globalThis.picorubyRefs[ref_id];
    if (ws && ws.readyState === WebSocket.OPEN) {
      ws.send(UTF8ToString(data, data_len, true));
    }
  } catch(e) {
    console.error('WebSocket send failed:', e);
  }
});

EM_JS(void, ws_send_binary, (int ref_id, const uint8_t* data, int length), {
  try {
    const ws = globalThis.picorubyRefs[ref_id];
    if (ws && ws.readyState === WebSocket.OPEN) {
      const buffer = new Uint8Array(HEAPU8.buffer, data, length);
      const copy = new Uint8Array(buffer);
      ws.send(copy.buffer);
    }
  } catch(e) {
    console.error('WebSocket send_binary failed:', e);
  }
});

EM_JS(void, ws_close, (int ref_id), {
  try {
    const ws = globalThis.picorubyRefs[ref_id];
    if (ws) {
      ws.close();
    }
  } catch(e) {
    console.error('WebSocket close failed:', e);
  }
});

EM_JS(int, ws_ready_state, (int ref_id), {
  try {
    const ws = globalThis.picorubyRefs[ref_id];
    if (ws) {
      return ws.readyState;
    }
    return -1;
  } catch(e) {
    return -1;
  }
});

EM_JS(void, ws_set_binary_type, (int ref_id, const char* type, int type_len), {
  try {
    const ws = globalThis.picorubyRefs[ref_id];
    if (ws) {
      ws.binaryType = UTF8ToString(type, type_len, true);
    }
  } catch(e) {
    console.error('WebSocket set_binary_type failed:', e);
  }
});

EM_JS(int, ws_get_binary_type, (int ref_id, char* buffer, int buffer_size), {
  try {
    const ws = globalThis.picorubyRefs[ref_id];
    if (ws && ws.binaryType) {
      const type = ws.binaryType;
      const bytes = lengthBytesUTF8(type) + 1;
      if (bytes <= buffer_size) {
        stringToUTF8(type, buffer, buffer_size);
        return bytes - 1;
      }
    }
    return 0;
  } catch(e) {
    return 0;
  }
});

EM_JS(void, ws_set_onopen, (int ref_id, uintptr_t callback_id), {
  const ws = globalThis.picorubyRefs[ref_id];
  ws.onopen = (event) => {
    const eventRefId = globalThis.picorubyRefs.push(event) - 1;
    ccall(
      'call_ruby_callback_oneshot',
      'void',
      ['number', 'number'],
      [callback_id, eventRefId]
    );
  };
});

EMSCRIPTEN_KEEPALIVE void
call_ruby_callback_with_binary_data(uintptr_t callback_id, uint8_t *data, int length)
{
  if (!global_mrb) {
    free(data);
    return;
  }
  mrb_value data_str = mrb_str_new(global_mrb, (const char *)data, length);
  free(data);
  push_event_to_callback_queue(global_mrb, callback_id, data_str);
}

EM_JS(void, ws_set_onmessage, (int ref_id, uintptr_t callback_id), {
  const ws = globalThis.picorubyRefs[ref_id];
  ws.onmessage = (event) => {
    let data = event.data;

    if (data instanceof ArrayBuffer) {
      const uint8Array = new Uint8Array(data);
      const length = uint8Array.length;
      const ptr = _malloc(length);
      HEAPU8.set(uint8Array, ptr);

      ccall(
        'call_ruby_callback_with_binary_data',
        'void',
        ['number', 'number', 'number'],
        [callback_id, ptr, length]
      );
    } else {
      const eventRefId = globalThis.picorubyRefs.push(event) - 1;
      ccall(
        'call_ruby_callback',
        'void',
        ['number', 'number'],
        [callback_id, eventRefId]
      );
    }
  };
});

EM_JS(void, ws_set_onerror, (int ref_id, uintptr_t callback_id), {
  const ws = globalThis.picorubyRefs[ref_id];
  ws.onerror = (event) => {
    const eventRefId = globalThis.picorubyRefs.push(event) - 1;
    ccall(
      'call_ruby_callback_oneshot',
      'void',
      ['number', 'number'],
      [callback_id, eventRefId]
    );
  };
});

EM_JS(void, ws_set_onclose, (int ref_id, uintptr_t callback_id), {
  const ws = globalThis.picorubyRefs[ref_id];
  ws.onclose = (event) => {
    const eventRefId = globalThis.picorubyRefs.push(event) - 1;
    ccall(
      'call_ruby_callback_oneshot',
      'void',
      ['number', 'number'],
      [callback_id, eventRefId]
    );
  };
});

static mrb_value
mrb_websocket_initialize(mrb_state *mrb, mrb_value self)
{
  const char *url;
  mrb_int url_len;
  mrb_get_args(mrb, "s", &url, &url_len);

  int ref_id = ws_new(url, (int)url_len);
  if (ref_id < 0) {
    mrb_raise(mrb, E_RUNTIME_ERROR, "Failed to create WebSocket");
  }

  picorb_websocket *data = (picorb_websocket *)mrb_malloc(mrb, sizeof(picorb_websocket));
  data->ref_id = ref_id;
  DATA_PTR(self) = data;
  DATA_TYPE(self) = &picorb_websocket_type;

  return self;
}

static mrb_value
mrb_websocket_send(mrb_state *mrb, mrb_value self)
{
  const char *data;
  mrb_int data_len;
  mrb_get_args(mrb, "s", &data, &data_len);

  picorb_websocket *ws = (picorb_websocket *)DATA_PTR(self);
  if (!ws) {
    mrb_raise(mrb, E_RUNTIME_ERROR, "WebSocket not initialized");
  }

  ws_send(ws->ref_id, data, (int)data_len);
  return mrb_nil_value();
}

static mrb_value
mrb_websocket_send_binary(mrb_state *mrb, mrb_value self)
{
  mrb_value data_str;
  mrb_get_args(mrb, "S", &data_str);

  picorb_websocket *ws = (picorb_websocket *)DATA_PTR(self);
  if (!ws) {
    mrb_raise(mrb, E_RUNTIME_ERROR, "WebSocket not initialized");
  }

  const uint8_t *data = (const uint8_t *)RSTRING_PTR(data_str);
  int length = RSTRING_LEN(data_str);

  ws_send_binary(ws->ref_id, data, length);
  return mrb_nil_value();
}

static mrb_value
mrb_websocket_close(mrb_state *mrb, mrb_value self)
{
  picorb_websocket *ws = (picorb_websocket *)DATA_PTR(self);
  if (!ws) {
    mrb_raise(mrb, E_RUNTIME_ERROR, "WebSocket not initialized");
  }

  ws_close(ws->ref_id);
  return mrb_nil_value();
}

static mrb_value
mrb_websocket_ready_state(mrb_state *mrb, mrb_value self)
{
  picorb_websocket *ws = (picorb_websocket *)DATA_PTR(self);
  if (!ws) {
    mrb_raise(mrb, E_RUNTIME_ERROR, "WebSocket not initialized");
  }

  int state = ws_ready_state(ws->ref_id);
  return mrb_int_value(mrb, state);
}

static mrb_value
mrb_websocket_set_onopen(mrb_state *mrb, mrb_value self)
{
  mrb_int callback_id;
  mrb_get_args(mrb, "i", &callback_id);

  picorb_websocket *ws = (picorb_websocket *)DATA_PTR(self);
  if (!ws) {
    mrb_raise(mrb, E_RUNTIME_ERROR, "WebSocket not initialized");
  }

  ws_set_onopen(ws->ref_id, (uintptr_t)callback_id);
  return mrb_nil_value();
}

static mrb_value
mrb_websocket_set_onmessage(mrb_state *mrb, mrb_value self)
{
  mrb_int callback_id;
  mrb_get_args(mrb, "i", &callback_id);

  picorb_websocket *ws = (picorb_websocket *)DATA_PTR(self);
  if (!ws) {
    mrb_raise(mrb, E_RUNTIME_ERROR, "WebSocket not initialized");
  }

  ws_set_onmessage(ws->ref_id, (uintptr_t)callback_id);
  return mrb_nil_value();
}

static mrb_value
mrb_websocket_set_onerror(mrb_state *mrb, mrb_value self)
{
  mrb_int callback_id;
  mrb_get_args(mrb, "i", &callback_id);

  picorb_websocket *ws = (picorb_websocket *)DATA_PTR(self);
  if (!ws) {
    mrb_raise(mrb, E_RUNTIME_ERROR, "WebSocket not initialized");
  }

  ws_set_onerror(ws->ref_id, (uintptr_t)callback_id);
  return mrb_nil_value();
}

static mrb_value
mrb_websocket_set_onclose(mrb_state *mrb, mrb_value self)
{
  mrb_int callback_id;
  mrb_get_args(mrb, "i", &callback_id);

  picorb_websocket *ws = (picorb_websocket *)DATA_PTR(self);
  if (!ws) {
    mrb_raise(mrb, E_RUNTIME_ERROR, "WebSocket not initialized");
  }

  ws_set_onclose(ws->ref_id, (uintptr_t)callback_id);
  return mrb_nil_value();
}

static mrb_value
mrb_websocket_set_binary_type(mrb_state *mrb, mrb_value self)
{
  mrb_value type;
  mrb_get_args(mrb, "S", &type);

  picorb_websocket *ws = (picorb_websocket *)DATA_PTR(self);
  if (!ws) {
    mrb_raise(mrb, E_RUNTIME_ERROR, "WebSocket not initialized");
  }

  ws_set_binary_type(ws->ref_id, RSTRING_PTR(type), (int)RSTRING_LEN(type));
  return type;
}

static mrb_value
mrb_websocket_get_binary_type(mrb_state *mrb, mrb_value self)
{
  picorb_websocket *ws = (picorb_websocket *)DATA_PTR(self);
  if (!ws) {
    mrb_raise(mrb, E_RUNTIME_ERROR, "WebSocket not initialized");
  }

  char buffer[32];
  int len = ws_get_binary_type(ws->ref_id, buffer, sizeof(buffer));
  if (len > 0) {
    return mrb_str_new(mrb, buffer, len);
  }
  return mrb_nil_value();
}

void
mrb_websocket_init(mrb_state *mrb)
{
  struct RClass *module_JS = mrb_define_module_id(mrb, MRB_SYM(JS));
  class_WebSocket = mrb_define_class_under_id(mrb, module_JS, MRB_SYM(WebSocket), mrb->object_class);
  MRB_SET_INSTANCE_TT(class_WebSocket, MRB_TT_DATA);
  /* a copy would share the connection */
  picorb_define_nocopy(mrb, class_WebSocket);

  mrb_define_method_id(mrb, class_WebSocket, MRB_SYM(initialize), mrb_websocket_initialize, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, class_WebSocket, MRB_SYM(send), mrb_websocket_send, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, class_WebSocket, MRB_SYM(send_binary), mrb_websocket_send_binary, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, class_WebSocket, MRB_SYM(close), mrb_websocket_close, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_WebSocket, MRB_SYM(ready_state), mrb_websocket_ready_state, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_WebSocket, MRB_SYM(binary_type), mrb_websocket_get_binary_type, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_WebSocket, MRB_SYM_E(binaryType), mrb_websocket_set_binary_type, MRB_ARGS_REQ(1));
  mrb_define_private_method_id(mrb, class_WebSocket, MRB_SYM(_set_onopen), mrb_websocket_set_onopen, MRB_ARGS_REQ(1));
  mrb_define_private_method_id(mrb, class_WebSocket, MRB_SYM(_set_onmessage), mrb_websocket_set_onmessage, MRB_ARGS_REQ(1));
  mrb_define_private_method_id(mrb, class_WebSocket, MRB_SYM(_set_onerror), mrb_websocket_set_onerror, MRB_ARGS_REQ(1));
  mrb_define_private_method_id(mrb, class_WebSocket, MRB_SYM(_set_onclose), mrb_websocket_set_onclose, MRB_ARGS_REQ(1));

  mrb_define_const_id(mrb, class_WebSocket, MRB_SYM(CONNECTING), mrb_int_value(mrb, 0));
  mrb_define_const_id(mrb, class_WebSocket, MRB_SYM(OPEN), mrb_int_value(mrb, 1));
  mrb_define_const_id(mrb, class_WebSocket, MRB_SYM(CLOSING), mrb_int_value(mrb, 2));
  mrb_define_const_id(mrb, class_WebSocket, MRB_SYM(CLOSED), mrb_int_value(mrb, 3));
}
