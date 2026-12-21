# PicoRuby Debugger

A Chrome DevTools extension for debugging [PicoRuby.WASM](https://github.com/picoruby/picoruby)
applications in the browser.

## Features

- **IRB terminal** - Run IRB of CRuby with Reline in a terminal, with completion and colors
- **`binding.irb`** - Stop the program and run IRB on that binding
- **Component inspector** - Browse the Funicular component tree and inspect state

## Requirements

- Chrome 102 or later
- A PicoRuby.WASM application loaded from a debug package such as `@picoruby/wasm-wasi@X.Y.Z-debug`

The debugger requires the debug API (`mrb_eval_string` and others). Only debug
builds have it. The production package (`@picoruby/wasm-wasi@latest`) does not include
it. When a release build is detected the panel shows an error and the terminal
remains inactive.

This extension (0.3.0 and later) needs a debug build of 4.1.0 or later. An
older debug build has the step debugger of the extension 0.2. With such a
build, the terminal shows a message and remains inactive. The component
inspector continues to work.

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

### IRB terminal

Open the **PicoRuby** tab in Chrome DevTools. The panel shows a terminal
(xterm.js) when a page with `window.picorubyModule` (debug build) is open.
Press Enter in the terminal to start IRB at the top level of the page:

```
irb(main):001> 1 + 1
=> 2
irb(main):002> exit
```

IRB reads the keys through Reline, as in a terminal of CRuby. Completion
candidates appear while you type. Press Tab to select one. Colors, multiline
input and the history of the session also work. The history is not saved.

### IRB with `binding.irb`

Add `binding.irb` anywhere in your Ruby source code:

```ruby
def my_method(x)
  binding.irb   # IRB starts here
  x * 2
end
```

When the program reaches `binding.irb`, IRB of CRuby starts on that binding.
The terminal shows the prompt of IRB. Before it, the terminal shows the code
around the line, but only when the source file exists in the file system of
the wasm module. A script of the page (`<script type="text/ruby">`) or a
compiled `.mrb` has no such file, so the code does not show for them:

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
key, this task sleeps, and the other tasks and the page continue. Call
`binding.irb` in a task. These places cannot wait:

- A block that a C method calls, such as `Array#sort { }` and `Array#index { }`
- A listener with `sync: true`
- Code outside a task

In these places, `binding.irb` raises `RuntimeError` with the message
`binding.irb cannot wait here`.

One session runs at a time. A `binding.irb` of another task waits until the
session ends. A badge at the right end of the toolbar shows the number of
them, such as `1 binding.irb waiting`. Type `exit` in the
top-level IRB to let them start. A `binding.irb` in the code of the session
returns `nil` at once.

The terminal shows the output of the session's task only. The output of the
other tasks goes to the console of the page, as before the session.

When no panel reads the page, `binding.irb` writes a warning in the console of
the page after one second. The program continues to wait. Open the PicoRuby
panel to show the session.

The gem `picoruby-wasm-irb` gives `Binding#irb`. It loads IRB and its gems
from `WasmIRB.gem_path` (default `["/picoruby/gems"]`) in the file system of
the wasm module. When this directory does not exist, the first `binding.irb`
fetches `irb-gems.json` from the directory of `picoruby.js`. Then it writes the
files in the directory. The debug npm package contains `irb-gems.json`.

### Funicular component inspector

When the page uses [Funicular](https://picoruby.org/funicular) with debug mode
enabled (`$__funicular_debug__ = true`), a **Components** panel appears
alongside the terminal showing the live component tree. Click any component to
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

> Debug PicoRuby.WASM applications from Chrome DevTools: an IRB terminal, IRB on binding.irb, and the Funicular component inspector.

**Detailed description**:

> PicoRuby Debugger adds a dedicated panel to Chrome DevTools for inspecting and debugging web applications built with PicoRuby.WASM.
>
> Features:
> - A terminal that runs IRB of CRuby with Reline in the running PicoRuby instance, with completion and colors
> - Stop the program with binding.irb anywhere in your Ruby source, and run IRB on that binding
> - Browse the Funicular component tree and inspect component state
>
> Requirements: PicoRuby.WASM debug build 4.1.0 or later (rake wasm:debug). Release builds are not supported.
>
> Open source: https://github.com/picoruby/picoruby

**Single purpose**: Debug PicoRuby.WASM applications in browser DevTools.

## Privacy

This extension does not collect, store, or transmit any data.
All debugging information is read from the local browser session and displayed
only within DevTools. See the full [Privacy Policy](https://picoruby.org/picoruby-wasm-debugger-privacy-policy).

## License

MIT - see the [PicoRuby repository](https://github.com/picoruby/picoruby) for details.

The extension contains xterm.js 6.0.0 and its fit addon 0.11.0 in
`vendor/xterm/`. They are under the MIT license. See `vendor/xterm/LICENSE`
and `vendor/xterm/LICENSE.addon-fit`.
