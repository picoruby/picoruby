# PicoRuby Debugger

A Chrome DevTools extension for debugging [PicoRuby.WASM](https://github.com/picoruby/picoruby)
applications in the browser.

## Features

- **REPL** - Evaluate Ruby expressions in the context of the running application
- **`binding.irb`** - Stop the program and run IRB of CRuby on that binding
- **Component inspector** - Browse the Funicular component tree and inspect state

## Requirements

- Chrome 102 or later
- A PicoRuby.WASM application loaded from a debug package such as `@picoruby/wasm-wasi@X.Y.Z-debug`

The debugger requires the debug API (`mrb_eval_string` and others). Only debug
builds have it. The production package (`@picoruby/wasm-wasi@latest`) does not include
it. When a release build is detected the panel shows an error and the REPL
remains inactive.

### Using the debug package (no local build required)

Replace your script tag or import with a debug package:

```html
<!-- CDN -->
<script src="https://cdn.jsdelivr.net/npm/@picoruby/wasm-wasi@X.Y.Z-debug/dist/init.iife.js"></script>
```

```js
// npm
import { loadPicoRuby } from '@picoruby/wasm-wasi@X.Y.Z-debug';
```

Use `@head-debug` when you need the latest HEAD debug build.

Switch back to `@latest` before deploying to production.

### Building locally

Alternatively, build from source:

```bash
rake wasm:debug
```

## Installation

### From the Chrome Web Store

*(Link will be added after publication.)*

### Developer mode (load unpacked)

1. Clone or download this repository
2. Open Chrome and navigate to `chrome://extensions`
3. Enable **Developer mode** (top-right toggle)
4. Click **Load unpacked** and select the `debugger/` directory

## Usage

### REPL

Open the **PicoRuby** tab in Chrome DevTools. The REPL is available as long as
a page with `window.picorubyModule` (debug build) is open.

```
irb:001> 1 + 1
=> 2
irb:002> puts "hello"
hello
=> nil
```

### IRB with `binding.irb`

Add `binding.irb` anywhere in your Ruby source code:

```ruby
def my_method(x)
  binding.irb   # IRB starts here
  x * 2
end
```

When the program reaches `binding.irb`, IRB of CRuby starts on that binding.
The panel shows the code around the line and the prompt of IRB:

```
From: app/my_class.rb @ line 2 :

    1: def my_method(x)
 => 2:   binding.irb   # IRB starts here
    3:   x * 2
    4: end

irb(#<MyClass>):001> x
=> 21
irb(#<MyClass>):002> exit
```

Use the commands of IRB, such as `show_source`, `ls` and `help`. Type `exit`
to resume the program.

The session runs in the task that called `binding.irb`. While IRB waits for a
line, this task sleeps, and the other tasks and the page continue. Call
`binding.irb` in a task. An event handler that runs synchronously cannot wait.

The gem `picoruby-wasm-irb` gives `Binding#irb`. It loads IRB and its gems
from `WasmIRB.gem_path` (default `["/picoruby/gems"]`) in the file system of
the wasm module. When this directory does not exist, the first `binding.irb`
fetches `irb-gems.json` from the directory of `picoruby.js`. Then it writes the
files in the directory. The debug npm package contains `irb-gems.json`.

### Funicular component inspector

When the page uses [Funicular](https://picoruby.org/funicular) with debug mode
enabled (`$__funicular_debug__ = true`), a **Components** panel appears
alongside the REPL showing the live component tree. Click any component to
inspect its state and instance variables.

## Reproducing the panel's calls under Node

`mrbgems/picoruby-wasm/tools/debugger-repro.mjs` drives the same C entry
points the panel uses (`mrb_get_component_debug_info`,
`mrb_get_component_state_by_id`, `mrb_eval_string`) against a Funicular
Rails app, without a browser. It loads the app's own
`public/picoruby/debug/` build into jsdom, logs in to the running Rails
dev server, loads the real page and `app.mrb`, runs the scheduler loop from
`init.iife.js`, and then polls like `panel.js` does. A watchdog thread
reports a ccall that never returns; the per-second stats expose a
scheduler spin.

Requirements: the Rails dev server running, `jsdom` in the app's
`node_modules` (Funicular's client tests need it too), and optionally
`fake-indexeddb` for a persistent local database.

```bash
node mrbgems/picoruby-wasm/tools/debugger-repro.mjs \
  --app ~/work/my-funicular-app --live http://localhost:3000/chat \
  --user alice --password secret \
  --inspect-component 1,2,3      # "click" these components in the COMPONENTS pane
```

Other switches: `--no-tree-poll` to bisect,
`--probe '<ruby>'` to evaluate an expression through `mrb_eval_string`
periodically, `--gc-stress-ms` to force GC inside synchronous evals,
`--fake-idb <dir>`. See the header of the script for the full list.

## Packaging for Chrome Web Store submission

Run from the PicoRuby repository root:

```bash
rake wasm:zip_debugger
```

This produces `picoruby-debugger-X.Y.Z.zip` in the repository root, with
`README.md` and the privacy policy HTML excluded. Upload this file to the
Chrome Web Store Developer Dashboard.

### Store listing

**Short description** (132 chars max):

> Debug PicoRuby.WASM applications from Chrome DevTools: REPL, IRB on binding.irb, and the Funicular component inspector.

**Detailed description**:

> PicoRuby Debugger adds a dedicated panel to Chrome DevTools for inspecting and debugging web applications built with PicoRuby.WASM.
>
> Features:
> - Interactive Ruby REPL evaluated in the context of the running PicoRuby instance
> - Stop the program with binding.irb anywhere in your Ruby source, and run IRB of CRuby on that binding
> - Browse the Funicular component tree and inspect component state
>
> Requirements: PicoRuby.WASM debug build (rake wasm:debug). Release builds are not supported.
>
> Open source: https://github.com/picoruby/picoruby

**Single purpose**: Debug PicoRuby.WASM applications in browser DevTools.

## Privacy

This extension does not collect, store, or transmit any data.
All debugging information is read from the local browser session and displayed
only within DevTools. See the full [Privacy Policy](https://picoruby.org/picoruby-wasm-debugger-privacy-policy).

## License

MIT - see the [PicoRuby repository](https://github.com/picoruby/picoruby) for details.
