# PicoRuby.wasm Architecture

This document explains the core architecture of PicoRuby.wasm, focusing on the task-based execution model and how asynchronous operations integrate with exception handling.

## About sleep and sleep_ms

These functions work like yield and do not block browser UI.
See mrbgems/picoruby-mruby/lib/mruby/mrbgems/mruby-task/src/task.c for details.


## Task-Based Execution Model

PicoRuby WASM uses a **cooperative multitasking model** that integrates Ruby tasks with the JavaScript event loop. The browser bootstrap runs a small host loop (`run` in `init.iife.js`); each loop advances PicoRuby ticks and pumps the mruby-task single-step scheduler for a short time budget:

```
JavaScript Event Loop (host loop: a message when work remains, a 4 ms timer when idle)
  |
  ├─> mrb_tick_wasm()    // Timer processing, wake sleeping tasks
  |
  └─> mrb_run_step()     // Advance one ready task or one scheduler-driven GC step
       |
       └─> mrb_task_run_once()
            |
            └─> mrb_vm_exec()  // Execute Ruby bytecode
```

The host loop may call `mrb_run_step_status()` multiple times per JavaScript callback, bounded by the configured time budget, so PicoRuby does not depend on a browser frame callback for progress. The older `mrb_run_step()` export remains as a compatibility wrapper.

`mrb_task_run_once()` also integrates with `GC.scheduler_driven`: when no Ruby task is ready, it advances one scheduler-driven GC step if GC work is pending. PicoRuby.wasm enables `GC.scheduler_driven` during VM initialization so allocation-synchronous GC work does not land on latency-sensitive JavaScript callback paths. The host loop distinguishes progress from true idle so GC can keep moving without busy-pumping the VM while idle.

The host loop selects how the next `run` starts:

- A task made progress or GC work remains: the loop posts a message to a `MessageChannel`. The next `run` starts as soon as the browser can start it. The loop does not use `setTimeout(run, 0)` for this, because the browser rounds a nested timer up to 4 ms.
- No task is ready: the loop sets a 4 ms timer (`IDLE_DELAY`). The timer keeps the ticks and the sleeping tasks moving.

A callback from JavaScript can make a task ready while the loop waits on the idle timer. Examples are a settled promise and a DOM event. The C entry points of these callbacks call `Module.picorubyWake()`. This function cancels the idle timer and posts the message, so the task does not wait for the end of the timer. A host that does not define `picorubyWake` (the Node test runner) polls by itself.

Each Ruby task is a separate execution context with its own:
- Call stack (stored in heap via `mrb_context`)
- Local variables
- Exception state
- Priority and scheduling parameters

## Asynchronous Operations and Exception Safety

A critical design aspect is how **asynchronous JavaScript operations** (like `fetch()`, `setTimeout()`, `addEventListener()`) integrate with Ruby's **exception handling** (raise/rescue).

### The Challenge

Ruby uses `setjmp/longjmp` for exception handling. Emscripten's default `longjmp` implementation uses JavaScript exceptions, which **cannot cross async boundaries**:

```
Ruby: fetch() do ... raise ... end
       |
       v
C: mrb_vm_exec()
   setjmp() established
       |
       v
JS: Promise.then()
       |  [ASYNC BOUNDARY - different call stack]
       v
   longjmp()  // ERROR: setjmp is on a different call stack!
```

### Our Solution: Task Suspension Model

PicoRuby WASM **explicitly manages async boundaries** using task suspension:

```
1. Ruby callback registered
   JS.global.fetch('url') do |response|
     raise "error"  // This will work correctly!
   rescue => e
     puts e.message
   end

2. Suspend task BEFORE async operation
   mrb_suspend_task(current_task)
   // setjmp scope is EXITED here

3. JavaScript Promise resolves
   Promise.then(result => {
     // New C call stack starts here
     ccall('resume_promise_task', ...)
   })

4. Resume task with NEW setjmp
   mrb_resume_task(task)
     |
     v
   mrb_task_run_once()
     |
     v
   mrb_vm_exec()
     // NEW setjmp() established on current C stack
     |
     v
   Execute Ruby callback
     raise "error"  // longjmp() to NEW setjmp - SAFE!
```

**Key Points:**

1. **Task suspension exits setjmp scope**: When `mrb_suspend_task()` is called, we return from `mrb_vm_exec()`, completely exiting the setjmp scope.

2. **Promise callback starts fresh C stack**: JavaScript's `Promise.then()` callback invokes a new C function (`resume_promise_task`) with a clean call stack.

3. **New setjmp on task resume**: When `mrb_vm_exec()` is called again during task resumption, a **new setjmp** is established on the current C stack.

4. **longjmp never crosses boundaries**: Ruby exceptions (longjmp) only occur within a single `mrb_vm_exec()` call, always targeting the setjmp on the same C stack.

This design ensures that **ASYNCIFY=1 is not required**, avoiding the 50%+ code size increase and performance overhead.

## Why ASYNCIFY=1 is Not Needed

**ASYNCIFY=1** is an Emscripten feature that transforms WASM code to save/restore the entire call stack, enabling `longjmp` across async boundaries. However:

- **Cost**: 50%+ increase in WASM file size, runtime performance overhead
- **Unnecessary**: Our task suspension model already handles async boundaries correctly
- **Verified**: Comprehensive test suite (see `demo/www/longjmp/`) validates exception safety in:
  - Nested async operations (3 levels deep)
  - Multiple concurrent tasks
  - ensure clauses
  - Exception re-raising
  - Deep recursion + async
  - Custom exception classes
  - 100 parallel tasks (stress test)

All tests pass without ASYNCIFY=1, confirming the architecture is sound.

## Critical Design Principles

When modifying this codebase, **preserve these invariants** to maintain exception safety:

### 1. Always Suspend Tasks Before Async Operations

```c
// CORRECT
mrb_suspend_task(mrb, current_task);
setup_promise_handler(promise_id, ...);  // Async operation

// WRONG - DO NOT DO THIS
setup_promise_handler(promise_id, ...);  // Async without suspension
// Task still thinks it's running, setjmp is still active
```

### 2. Resume Tasks in Fresh Call Stack

```javascript
// CORRECT
promise.then((result) => {
  ccall('resume_promise_task', ...);  // Fresh C stack
});

// WRONG - DO NOT DO THIS
promise.then((result) => {
  // Direct execution without going through resume mechanism
});
```

### 3. Let mrb_vm_exec() Manage setjmp

```c
// CORRECT - Let mrb_vm_exec handle setjmp
mrb_value
mrb_task_run_once(mrb_state *mrb)
{
  mrb_tcb *tcb = q_ready_;
  mrb->c = &tcb->c;
  tcb->value = mrb_vm_exec(mrb, ...);  // setjmp happens here
  // ...
}

// WRONG - DO NOT DO THIS
// Never manually call setjmp outside mrb_vm_exec
if (setjmp(buf) == 0) {  // WRONG!
  mrb_vm_exec(mrb, ...);
}
```

### 4. Each Task Gets Independent Context

```c
// CORRECT - Each task has its own mrb_context
typedef struct RTcb {
  struct mrb_context c;  // Per-task context with own stack
  // ...
} mrb_tcb;

// When running task:
mrb->c = &tcb->c;  // Switch context

// WRONG - DO NOT DO THIS
// Never share mrb_context between tasks
```

### 5. Never Suspend Inside a Synchronous Listener

`addEventListener(..., sync: true)` runs the Ruby block from
`call_ruby_callback_sync_event()` (`src/mruby/js.c`), on the JavaScript event
dispatch stack. There is no task to suspend there, so the dispatch takes
`mrb->task.scheduler_lock` for its duration, turning every asynchronous Task API
(`mrb_suspend_task`, blocking `Task::Queue#pop`, ...) into a clean `RuntimeError`.

```c
// CORRECT - call the block on the current context, catching any longjmp
mrb->task.scheduler_lock++;
mrb_value r = mrb_protect_error(mrb, sync_dispatch_body, &args, &error);
mrb->task.scheduler_lock--;

// WRONG - DO NOT DO THIS
mrb_funcall(mrb, block, "call", 1, event);  // an exception longjmps into the JS frame
```

Two entry situations, both handled by the above:

- **Between host loop steps**: `execute_task()` has restored `mrb->c` to the root
  context and `mrb->jmp` is `NULL`. `mrb_protect_error` installs the jmpbuf.
- **Re-entrant** (Ruby called `element.click` / `dispatchEvent`): `mrb->c` is the
  running task's context with a `cci > 0` frame below, which is the ordinary
  `mrb_yield` re-entrancy the VM already handles.

### 6. Test Exception Handling After Changes

After any modification to task scheduling, async operations, or exception handling:

1. Build: `rake wasm:clean && rake wasm:build_debug`
2. Run test server: `rake wasm:server`
3. Open: http://localhost:8080/longjmp/index.html
4. **Run ALL tests** and verify each one passes
5. Check browser console for errors

**If any test fails**, the async/exception boundary has been broken.

## File Structure

```
picoruby-wasm/
├── mrbgem.rake              # Build configuration (emcc flags)
├── src/
│   └── mruby/
│       ├── js.c             # JavaScript interop, callbacks, timers
│       └── wasm.c           # WASM initialization, main loop
├── demo/
│   └── www/
│       ├── longjmp/         # Exception handling test suite (index.html + cases)
│       └── *.html           # Usage examples
└── npm/                     # NPM package for distribution
```

### Key Files for Async/Exception Handling

- **`src/mruby/js.c`**
  - `setup_promise_handler()`: Registers Promise.then callback
  - `resume_promise_task()`: Resumes task after Promise resolves
  - `js_add_event_listener()`: DOM event handling
  - `js_set_timeout()`: Timer scheduling
  - `call_ruby_callback()`: Generic callback invocation
  - `call_ruby_callback_sync_event()`: Synchronous listener dispatch (`sync: true`)

- **`../../picoruby-mruby/src/task.c`**
  - `mrb_suspend_task()`: Suspends task, exits setjmp scope
  - `mrb_resume_task()`: Resumes task, will establish new setjmp
  - `mrb_task_run_once()`: Task execution wrapper, calls mrb_vm_exec

- **`../../picoruby-mruby/src/vm.c`**
  - `mrb_vm_exec()`: VM execution with setjmp/longjmp for exceptions

## Testing

### Exception Handling Test Suite

Located in `demo/www/longjmp/`, the test suite validates async exception safety.
`longjmp/index.html` links to every case below:

| Test | Purpose |
|------|---------|
| `nested_async.html` | 3-level nested async with exception |
| `multi_task.html` | Multiple independent tasks |
| `ensure.html` | ensure clause execution |
| `reraise.html` | Exception re-raising |
| `deep_recursion.html` | Deep call stack + async |
| `custom_exception.html` | Custom exception classes |
| `promise_chain.html` | Chained Promise callbacks |
| `stress.html` | 100 parallel tasks |

**All tests must pass** to ensure async boundary safety.

### Running Tests

```bash
cd lib/picoruby/mrbgems/picoruby-wasm
rake
cd demo
python3 -m http.server 8080
# Open http://localhost:8080/www/longjmp/index.html
```

## Build Configuration

### Emscripten Flags (mrbgem.rake)

```ruby
emcc options:
  -s WASM=1                      # WebAssembly output
  -s EXPORT_ES6=1                # ES6 module export
  -s MODULARIZE=1                # Wrap in module
  -s INITIAL_MEMORY=16MB         # Initial heap size
  -s ALLOW_MEMORY_GROWTH=1       # Dynamic memory
  -s ENVIRONMENT=web             # Browser target
  -s WASM_ASYNC_COMPILATION=1    # Async compilation
```

**Note**: `ASYNCIFY=1` is **NOT** used. Our task suspension model eliminates the need for it.

### Why Not ASYNCIFY=1?

We explicitly avoid ASYNCIFY=1 because:

1. **Code Size**: Would increase WASM from ~1.6MB to ~2.4MB+ (50% increase)
2. **Performance**: Runtime overhead for stack save/restore operations
3. **Unnecessary**: Task suspension model already handles async correctly
4. **Proven**: All test cases pass without it

## Memory Management

### JavaScript Reference Management

JavaScript object references are stored in `globalThis.picorubyRefs` array:

```javascript
// Every JS method call adds a new reference:
const newRefId = globalThis.picorubyRefs.push(element) - 1;
```

References are released as follows:

- Primitive result: right after the value is copied into Ruby
- `JS::Object`: when GC frees the object
- Event of a synchronous listener: right after the handler returns, because the DOM makes the event inert once dispatch returns
- Block passed to a JS method: removed from `JS::Object::CALLBACKS` after JavaScript has collected the function made for it (`FinalizationRegistry`)

**Current Limitations**:

- Reference IDs are not reused, so `picorubyRefs.length` keeps increasing
- `JS::WebSocket` keeps its reference
- A cycle between Ruby and JavaScript is not collected: a JS object that holds a block, when a local variable around the block holds that object

### Task Contexts

Task contexts (TCB) are properly managed:
- Allocated in heap via `mrb_malloc()`
- Freed when task completes or is terminated
- Each task's `mrb_context` includes its own Ruby stack

No known issues with task memory management.

## See Also

- [async_operations.md](async_operations.md) - Guide to using async APIs
- [callback.md](callback.md) - Callback system details
- [interoperability_between_js_and_ruby.md](interoperability_between_js_and_ruby.md) - Data conversion
