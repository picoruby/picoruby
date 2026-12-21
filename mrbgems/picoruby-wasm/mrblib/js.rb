require 'machine'
require 'json'

module JS
  def self.document
    document = global[:document]
    if document.is_a?(JS::Element)
      document
    else
      raise 'Document object is not available'
    end
  end

  def self.generic_callbacks
    callbacks = global[:picorubyGenericCallbacks]
    if callbacks.is_a?(JS::Object)
      return callbacks
    else
      raise 'Generic callbacks object is not available'
    end
  end

  class Object
    CALLBACKS    = {}
    EVENT_QUEUES = {}
    EVENT_TASKS  = {}
    $promise_responses = {}
    $promise_errors = {}

    # Spawn a long-lived consumer task that drains one Task::Queue per callback.
    # The C dispatcher pushes events into the queue; the consumer calls the block.
    def self._spawn_event_consumer(callback_id, block)
      # `::` is required throughout JS::Object: it descends from BasicObject,
      # so a bare constant is not looked up in Object.
      q = ::Task::Queue.new
      EVENT_QUEUES[callback_id] = q
      CALLBACKS[callback_id]    = block
      EVENT_TASKS[callback_id]  = ::Task.new(name: "js-cb-#{callback_id}") do
        while true
          ev = q.pop
          break if ev.nil?
          begin
            block.call(ev)
          rescue ::StandardError => e
            # A bare `rescue` names StandardError, which this scope (under
            # BasicObject) cannot resolve: the callback's error would turn
            # into a NameError that ends the task.
            $stderr.puts "Callback #{callback_id}: #{e.class}: #{e.message}"
          end
        end
        CALLBACKS.delete(callback_id)
        EVENT_QUEUES.delete(callback_id)
        EVENT_TASKS.delete(callback_id)
      end
      callback_id
    end

    def self._close_event_queue(callback_id)
      q = EVENT_QUEUES[callback_id]
      q&.close
    end

    # sync: true runs the block on the JS event dispatch stack, so
    # preventDefault / stopPropagation and APIs gated on transient user
    # activation work. In exchange the block must not suspend: fetch, await and
    # blocking Task::Queue#pop raise inside it. Spawning is still fine
    # (Task.new, setTimeout, registering an async listener).
    # capture / once / passive map to the DOM listener options; passive is
    # left to the browser default unless given explicitly.
    # stop_propagation: true stops the event at this element, in the
    # dispatch. An asynchronous block cannot do that itself: it runs as a
    # task after the dispatch, when the listeners of the ancestors already
    # have the event.
    def addEventListener(event_type, sync: false, capture: false, once: false, passive: nil,
                         stop_propagation: false, &block)
      callback_id = block.object_id
      if sync
        ::JS::Object::CALLBACKS[callback_id] = block
      else
        ::JS::Object._spawn_event_consumer(callback_id, block)
      end
      _add_event_listener(callback_id, event_type, sync, capture, once,
                          passive.nil? ? -1 : (passive ? 1 : 0),
                          stop_propagation ? true : false)
      callback_id
    end

    # Called from C (call_ruby_callback_sync_event) for sync: true listeners.
    def self._dispatch_sync(callback_id, event, once)
      block = CALLBACKS[callback_id]
      CALLBACKS.delete(callback_id) if once
      return unless block
      begin
        block.call(event)
      rescue ::StandardError => e
        $stderr.puts "Callback #{callback_id}: #{e.class}: #{e.message}"
      end
    end

    def self.register_callback(name, &block)
      callback_id = block.object_id
      _register_callback(callback_id, name)
      CALLBACKS[callback_id] = block
      callback_id
    end

    def self.removeEventListener(callback_id)
      return false unless callback_id
      # A sync listener has no consumer task to clean up after it, and a
      # once-listener that already fired makes the JS call return false, so
      # drop the block unconditionally.
      CALLBACKS.delete(callback_id)
      begin
        # _removeEventListener is the C path; it works in Node too, unlike
        # the window-only _js_remove_event_listener_wrapper helper.
        result = ::JS.global._removeEventListener(callback_id)
        _close_event_queue(callback_id) if result
        result
      rescue ::StandardError
        _close_event_queue(callback_id)
        false
      end
    end

    # Raise the pending error stored by the C promise-error resume path for
    # callback_id, if any, cleaning up both global hashes first.
    def _raise_pending_promise_error(callback_id)
      return unless $promise_errors.key?(callback_id)
      message = $promise_errors[callback_id]
      $promise_errors.delete(callback_id)
      $promise_responses.delete(callback_id)
      # Kernel.raise: self is a JS object (BasicObject), Kernel#raise is absent
      ::Kernel.raise message
    end

    def fetch(url, options = nil, &block)
      # Kernel.raise: self is a JS object (BasicObject), Kernel#raise is absent
      ::Kernel.raise ::ArgumentError, "JS::Object#fetch requires a block: use `fetch(url) { |resp| ... }`" unless block
      callback_id = block.object_id
      if options
        options_json = ::JSON.generate(options)
        _fetch_with_options_and_suspend(url, options_json, callback_id)
      else
        _fetch_and_suspend(url, callback_id)
      end
      _raise_pending_promise_error(callback_id)
      block.call($promise_responses[callback_id])
      $promise_responses.delete(callback_id)
    end

    def setTimeout(delay_ms, &block)
      callback_id = block.object_id
      ::JS::Object._spawn_event_consumer(callback_id, block)
      _set_timeout(callback_id, delay_ms)
      callback_id
    end

    def clearTimeout(callback_id)
      return false unless callback_id
      success = _clear_timeout(callback_id)
      ::JS::Object._close_event_queue(callback_id) if success
      success
    end

    # Read Blob, File, Response, or another object implementing arrayBuffer()
    # as a binary Ruby String without UTF-8 conversion.
    def to_binary
      # __id__: BasicObject has no object_id
      callback_id = self.__id__
      _to_binary_and_suspend(callback_id)
      _raise_pending_promise_error(callback_id)
      result = $promise_responses[callback_id]
      $promise_responses.delete(callback_id)
      result.to_s
    end

  end

  # Composite-type subclasses. wrap_ref_as_js_object in js.c picks the right
  # class based on the JS runtime type of the wrapped value.

  class Array < Object
    include ::Enumerable

    # Iterate over the wrapped JS array, yielding each element converted via
    # js_ref_to_ruby_value (primitives become Ruby native values).
    # Uses indexed access directly; calling #to_a here would infinite-loop
    # via Enumerable#to_a -> #each.
    def each(&block)
      return self unless block
      i = 0
      n = length
      while i < n
        yield self[i]
        i += 1
      end
      self
    end

    def size
      length
    end
  end

  class Function < Object
    # #call is defined in C on class_JS_Function and invokes the wrapped JS
    # function value directly (no `this` binding).
  end

  class Response < Object
  end

  class Event < Object
    # #preventDefault and #stopPropagation are defined in C on class_JS_Event.
  end

  class Element < Object
    # DOM element / Document. Methods (createElement, appendChild,
    # setAttribute, etc.) are defined in C on class_JS_Element.
  end

  class Promise < Object
    # Await a JS Promise. Suspends the current Ruby task until the Promise
    # resolves and returns the resolved value (auto-converted to a Ruby
    # native value if it is a primitive, otherwise wrapped as JS::Object).
    def await
      # __id__: BasicObject has no object_id
      callback_id = self.__id__
      _await_and_suspend(callback_id)
      _raise_pending_promise_error(callback_id)
      result = $promise_responses[callback_id]
      $promise_responses.delete(callback_id)
      result
    end

    # Promise#then - suspends task until Promise resolves, then calls block.
    def then(&block)
      result = await
      block.call(result) if block
      result
    end
  end

  module Bridge
    # Deep convert Ruby value to JS value
    # @param value [Object] Ruby object (Hash, Array, or primitive)
    # @return [JS::Object | Object] JS object or primitive value
    def self.to_js(value)
      case value
      when Hash
        hash_to_js_object(value)
      when ::Array
        array_to_js_array(value)
      else
        value
      end
    end

    private

    # Convert Ruby Hash to JS object
    # @param hash [Hash] Ruby hash
    # @return [JS::Object] JS object
    def self.hash_to_js_object(hash)
      js_obj = JS.global.create_object
      keys = hash.keys
      i = 0
      while i < keys.size
        key = keys[i]
        js_obj[key.to_s.to_sym] = to_js(hash[key])
        i += 1
      end
      js_obj
    end

    # Convert Ruby Array to JS array
    # @param array [Array] Ruby array
    # @return [JS::Object] JS array
    def self.array_to_js_array(array)
      js_array = JS.global.create_array
      i = 0
      while i < array.size
        js_array.push(to_js(array[i]))
        i += 1
      end
      js_array
    end
  end
end
