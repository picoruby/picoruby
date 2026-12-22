# Debugging PicoRuby.wasm Applications

PicoRuby.wasm ships with a Chrome DevTools extension. The extension gives a
terminal that runs IRB of CRuby, IRB on `binding.irb`, and an inspector of
Funicular components.

## Requirements

- Chrome 102 or later
- A page loaded from a debug build such as `@picoruby/wasm-wasi@X.Y.Z-debug`

The debug API (`mrb_eval_string` and others) is compiled only into debug builds.
Production builds (`@latest`) do not include it.
When the extension detects a release build it shows an error and the terminal
remains inactive.

The extension 0.3.0 and later needs a debug build of 4.1.0 or later. An older
debug build has the step debugger of the extension 0.2, which this extension
does not have. With such a build, the terminal shows a message and remains
inactive. The component inspector continues to work.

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
rake wasm:build_release_binaries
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

When the program reaches `binding.irb`, the terminal of the panel shows the
prompt of IRB, such as `irb(#<Calculator>):001>`. Use the commands of IRB,
such as `ls` and `help`. Type `exit` to resume the program.

Before the prompt, the terminal shows the code around the line, but only when
the source file exists in the file system of the wasm module. A script of the
page (`<script type="text/ruby">`) or a compiled `.mrb` has no such file, so
the code does not show for them.

IRB reads the keys through Reline, as in a terminal of CRuby:

- Completion candidates appear while you type. Press Tab to select one.
- IRB colors the input and the results.
- Multiline input, such as a `def`, gets the indentation of IRB.
- The up and down arrow keys move through the history of the session.

The session does not save the history, and IRB shows no document dialog. The
wasm module has no ri data for the dialog.

The session runs in the task that called `binding.irb`. While IRB waits for a
key, this task sleeps, and the other tasks and the page continue. Call
`binding.irb` in a task. These places cannot wait:

- A block that a C method calls, such as `Array#sort { }` and `Array#index { }`
- A listener with `sync: true`
- Code outside a task

In these places, `binding.irb` raises `RuntimeError` with the message
`binding.irb cannot wait here`. Call `binding.irb` before or after such code.
`WasmIRB.waitable?` tells whether the running code can wait.

One session runs at a time. A `binding.irb` of another task waits until the
session ends. A badge at the right end of the toolbar of the panel shows the
number of them, such as `1 binding.irb waiting`. A `binding.irb` in the code
of the session returns `nil` at once.

During a session, `$stdout` and `$stderr` send the output of the session's
task to the terminal. The output of the other tasks goes to the console of the
page, as before the session. A `Task.new` that you type in IRB is another
task, so its `puts` goes to the console.

When no panel reads the page, `binding.irb` writes a warning in the console of
the page after one second. The program continues to wait. Open the PicoRuby
panel in DevTools to show the session. The extension 0.2 does not read the
page, so the warning comes with it too.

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

When `WasmIRB.gems_url` is not set, `binding.irb` finds the URL in this order:

1. `Module.picorubyBaseURL` with `irb-gems.json`. `init.iife.js` sets
   `picorubyBaseURL` to the directory of `picoruby.js`.
2. `Module.locateFile("irb-gems.json", "")`. A page that makes the module
   itself, with no `init.iife.js`, can give `locateFile` to find
   `picoruby.wasm`.
3. `irb-gems.json`, relative to the page.

The fetch and the load of IRB occur again after each page load. The HTTP
cache of the browser keeps `irb-gems.json` between page loads.

## IRB at the top level

When no session runs, press Enter in the terminal. IRB then starts on
`TOPLEVEL_BINDING` in a new task of the page:

```
irb(main):001> MyClass.instance_methods(false)
=> [:foo, :bar]
irb(main):002> exit
```

While this session runs, a `binding.irb` of the program waits. Type `exit` to
let it start.

## Funicular component inspector

When the page uses [Funicular](https://picoruby.org/funicular) with the debug
global enabled, a **Components** panel appears alongside the terminal:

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
| `mrb_debug_protocol`            | Protocol number of the debug build |

The extension compares the number of `mrb_debug_protocol` with the number it
knows. When they are different, the terminal shows a message and remains
inactive. A debug build without `mrb_debug_protocol` is older than the
terminal.

The panel calls `mrb_eval_string` with `WasmIRB.start_toplevel` to start IRB
at the top level. An IRB session uses no other C function. Its bytes go
through `window.picorubyIrb`, a JavaScript object with these properties:

| Property    | Purpose                                                          |
|-------------|------------------------------------------------------------------|
| `active`    | `true` while a session runs                                      |
| `session`   | the number of the session: each session takes the next number    |
| `input`     | an Array of keys from the terminal: the extension pushes them    |
| `output`    | an Array of strings for the terminal: the extension takes them   |
| `rows`      | the number of rows of the terminal: the extension sets it        |
| `cols`      | the number of columns of the terminal: the extension sets it     |
| `waiting`   | the number of `binding.irb` calls that wait for the session      |
| `panelSeen` | the time of the last read (`Date.now()`): the extension sets it  |

Each key of `input` is an object `{session, data}`. The `data` string is what
the terminal sent at once: one key, or a paste. Reline treats the bytes that
come together as a paste, in which Enter is a newline.

The `session` number of a key is the number of the session that the terminal
showed. A session takes only the keys with its own number and drops the
others. One session can end and the next can start between two reads of the
extension. Then the keys for the first session do not go to the next one.

The extension reads `window.picorubyIrb` every 20 ms while a session runs,
and every 200 ms at other times.
