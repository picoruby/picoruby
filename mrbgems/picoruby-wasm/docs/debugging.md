# Debugging PicoRuby.wasm Applications

PicoRuby.wasm ships with a Chrome DevTools extension. The extension gives an
interactive Ruby REPL, IRB of CRuby on `binding.irb`, and an inspector of
Funicular components.

## Requirements

- Chrome 102 or later
- A page loaded from a debug build such as `@picoruby/wasm-wasi@X.Y.Z-debug`

The debug API (`mrb_eval_string` and others) is compiled only into debug builds.
Production builds (`@latest`) do not include it.
When the extension detects a release build it shows an error and the REPL
remains inactive.

## Installation

Install from the Chrome Web Store:
**[PicoRuby Debugger — Chrome Web Store](PLACEHOLDER)**

Or load unpacked for local development:

1. Open `chrome://extensions`
2. Enable **Developer mode**
3. Click **Load unpacked** and select `mrbgems/picoruby-wasm/debugger/`

## Using the debug package

Switch your page to a debug package. No local build is required.

```html
<!-- CDN (development only) -->
<script src="https://cdn.jsdelivr.net/npm/@picoruby/wasm-wasi@X.Y.Z-debug/dist/init.iife.js"></script>
```

```js
// npm
import { loadPicoRuby } from '@picoruby/wasm-wasi@X.Y.Z-debug';
```

Use `@head-debug` when you need the latest HEAD debug build.

Switch back to `@latest` before deploying to production.

To publish new production and debug builds from source:

```bash
rake wasm:npm:publish
```

## IRB with `binding.irb`

Call `binding.irb` anywhere in Ruby code to start IRB of CRuby at that point:

```ruby
def calculate(x, y)
  binding.irb   # IRB starts here
  x + y
end
```

When the program reaches `binding.irb`, the panel shows the code around the
line and the prompt of IRB, such as `irb(#<Calculator>):001>`. Use the
commands of IRB, such as `show_source`, `ls` and `help`. Type `exit` to
resume the program.

The session runs in the task that called `binding.irb`. While IRB waits for a
line, this task sleeps, and the other tasks and the page continue. Call
`binding.irb` in a task. An event handler that runs synchronously cannot wait.
A second `binding.irb` while a session runs returns `nil` at once.

The gem `picoruby-wasm-irb` gives `Binding#irb` in debug builds only. It loads
IRB and its gems from `WasmIRB.gem_path` (default `["/picoruby/gems"]`) in the
file system of the wasm module. The versions of the gems are those of the
Gemfile.lock of `picoruby-bin-picoirb`.

The file system of the wasm module is empty when the page loads. When the
first directory of `WasmIRB.gem_path` does not exist, the first `binding.irb`
fetches `irb-gems.json` and writes its files in this directory. The task waits
for the fetch. This file is beside `picoruby.js` in the debug npm package.
It contains about 5.8 MB of Ruby files (about 0.9 MB with gzip).

- Run `rake wasm:irb_gems` to make `npm/picoruby/debug/irb-gems.json` for a
  local debug build. `rake wasm:build_debug` runs it too.
- Set `WasmIRB.gems_url` to fetch the file from another URL.
- Set `WasmIRB.gem_path` to the directories of installed gems to skip the
  fetch, for example under Node with `NODERAWFS`.

The fetch and the load of IRB occur again after each page load. The HTTP
cache of the browser keeps `irb-gems.json` between page loads.

## REPL

The REPL is available at all times. When no IRB session runs, the REPL
evaluates expressions in the top-level context.

```
irb:001> 1 + 1
=> 2
irb:002> MyClass.instance_methods(false)
=> [:foo, :bar]
```

Input history is navigable with the up/down arrow keys.
The **Copy** button on each entry copies the input and output together.

## Funicular component inspector

When the page uses [Funicular](https://picoruby.org/funicular) with the debug
global enabled, a **Components** panel appears alongside the REPL:

```ruby
$__funicular_debug__ = true
```

The panel shows the live component tree. Clicking a component opens the
**Inspector** showing its `state` hash and instance variables. The tree
refreshes automatically every 500 ms.

## How the debug API works

The extension communicates with the page exclusively through
`chrome.devtools.inspectedWindow.eval`, which executes JavaScript in the
context of the inspected page. No background service worker or content script
is involved.

The JavaScript calls into the WASM module via `window.picorubyModule.ccall`:

| C function                      | Purpose                            |
|---------------------------------|------------------------------------|
| `mrb_eval_string`               | Evaluate Ruby in top-level context |
| `mrb_get_component_debug_info`  | Funicular component tree           |
| `mrb_get_component_state_by_id` | Funicular component state          |

An IRB session uses no C function. Its input and output go through
`window.picorubyIrb`, a JavaScript object with these properties:

| Property | Purpose                                                 |
|----------|---------------------------------------------------------|
| `active` | `true` while a session runs                             |
| `input`  | an Array of lines for IRB: the extension pushes them    |
| `output` | an Array of text that IRB wrote: the extension takes it |

The extension reads `window.picorubyIrb` every 200 ms.
