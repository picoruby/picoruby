(async function(global) {
  async function initPicoRuby() {
    // Import the factory function
    const baseURL = document.currentScript?.src ? new URL('.', document.currentScript.src).href : '';
    const { default: createModule } = await import(baseURL + 'picoruby.js');

    async function collectRubyScripts() {
      const rubyScripts = document.querySelectorAll('script[type="text/ruby"]');
      const taskPromises = Array.from(rubyScripts).map(async script => {
        if (script.src) {
          const response = await fetch(script.src);
          if (!response.ok) {
            throw new Error(`Failed to load ${script.src}: ${response.statusText}`);
          }
          const code = await response.text();
          const filename = script.src.split('/').pop() || script.src;
          return { code, filename };
        }
        return { code: script.textContent.trim(), filename: null };
      });
      return Promise.all(taskPromises);
    }

    async function collectMrbVMCode() {
      const mrbScripts = document.querySelectorAll('script[type="application/x-mrb"]');
      const taskPromises = Array.from(mrbScripts).map(async script => {
        const src = script.src;
        if (src) {
          const response = await fetch(src);
          if (!response.ok) {
            throw new Error(`Failed to load ${src}: ${response.statusText}`);
          }
          return await response.arrayBuffer();
        }
        return null;
      });
      const results = await Promise.all(taskPromises);
      return results.filter(Boolean);
    }

    // Create and initialize the module
    const Module = await createModule();

    // Expose Module for debugging (used by PicoRuby DevTools extension)
    window.picorubyModule = Module;
    // Where picoruby.js came from: Binding#irb of the debug build fetches
    // irb-gems.json from there
    Module.picorubyBaseURL = baseURL;

    Module.picorubyRun = function() {
      const MRB_TICK_UNIT = 4; // Must match the value in build_config/picoruby-wasm.rb
      const BATCH_DURATION = 16; // ~1 frame (16.67ms)
      const IDLE_DELAY = 4;
      const MAX_CATCHUP_TICKS = 10; // Cap to avoid freeze when tab returns from background
      const runStepStatus = Module._mrb_run_step_status || function() {
        const result = Module._mrb_run_step();
        return result < 0 ? -1 : 1;
      };
      const gcSchedulerPending = Module._mrb_gc_scheduler_pending_wasm || function() {
        return 0;
      };
      let lastTick = performance.now();
      let running = false;       // run() is on the stack
      let wakeRequested = false; // picorubyWake() came while run() was on the stack
      // The next run() is always one of two: a message (as soon as the
      // browser can) or the idle timer. A message is used for "now"
      // because the browser rounds setTimeout(run, 0) up to 4 ms when
      // timers nest.
      const NONE = 0, MESSAGE = 1, TIMER = 2;
      let pending = NONE;
      let timerId = 0;
      const channel = new MessageChannel();
      channel.port1.onmessage = run;
      function schedule(now) {
        if (now) {
          pending = MESSAGE;
          channel.port2.postMessage(0);
        } else {
          pending = TIMER;
          timerId = setTimeout(run, IDLE_DELAY);
        }
      }
      // The C side calls this when a callback from JS made a task ready
      // (a promise settled, an event arrived). Without it the task waits
      // for the end of the idle timer.
      Module.picorubyWake = function() {
        if (running) {
          wakeRequested = true;
          return;
        }
        if (pending === MESSAGE) return;
        clearTimeout(timerId);
        schedule(true);
      };
      // The C side calls this when a task goes to sleep (sleep, sleep_ms,
      // usleep). No tick comes while Ruby code runs, so the tick count is
      // behind the clock by the time that code took. The wake-up time of
      // the task is counted from the tick count: the late ticks come
      // here, before the count is read. lastTick moves with them, so the
      // next run() does not give them again. No cap: run() already cut a
      // long gap (a tab in the background) before any Ruby code ran.
      Module.picorubySyncTick = function() {
        const now = performance.now();
        while (now - lastTick >= MRB_TICK_UNIT) {
          Module._mrb_tick_wasm();
          lastTick += MRB_TICK_UNIT;
        }
      };
      function run() {
        running = true;
        pending = NONE;
        const now = performance.now();
        let tickCount = 0;
        while (now - lastTick >= MRB_TICK_UNIT && tickCount < MAX_CATCHUP_TICKS) {
          Module._mrb_tick_wasm();
          lastTick += MRB_TICK_UNIT;
          tickCount++;
        }
        if (now - lastTick >= MRB_TICK_UNIT) {
          lastTick = now;
        }
        const sliceStart = performance.now();
        let progressed = false;
        while (performance.now() - sliceStart < BATCH_DURATION) {
          const status = runStepStatus();
          if (status < 0) {
            console.error('mrb_run_step_status returned', status, '- scheduler continues');
            break;
          }
          if (status === 0) {
            break;
          }
          progressed = true;
        }
        const again = progressed || wakeRequested || gcSchedulerPending() === 1;
        running = false;
        wakeRequested = false;
        schedule(again);
      }
      run();
    };

    // Initialize WASM and start tasks
    Module.ccall('picorb_init', 'number', [], []);

    // Collect and create tasks from Ruby script tags
    try {
      const rubyTasks = await collectRubyScripts();
      rubyTasks.forEach(function(task) {
        if (task.filename) {
          Module.ccall('picorb_create_task_with_filename', 'number',
                       ['string', 'string'], [task.code, task.filename]);
        } else {
          Module.ccall('picorb_create_task', 'number', ['string'], [task.code]);
        }
      });
    } catch (error) {
      console.error('Error loading Ruby tasks:', error);
    }

    // Collect and create tasks from MRB data tags
    try {
      const mrbTasks = await collectMrbVMCode();
      mrbTasks.forEach(function(buffer) {
        const ptr = Module._malloc(buffer.byteLength);
        if (ptr === 0) {
          throw new Error('Failed to allocate memory in Wasm heap.');
        }
        try {
          Module.HEAPU8.set(new Uint8Array(buffer), ptr);
          const result = Module.ccall('picorb_create_task_from_mrb', 'number', ['number', 'number'], [ptr, buffer.byteLength]);
          if (result !== 0) {
            console.error('Failed to create task from mrb.');
          }
        } finally {
          Module._free(ptr);
        }
      });
    } catch (error) {
      console.error('Error loading MRB tasks:', error);
    }

    // Also support window.userTasks if present (for backward compatibility)
    if (window.userTasks) {
      window.userTasks.forEach(function(task) {
        Module.ccall('picorb_create_task', 'number', ['string'],
                     [typeof task === 'string' ? task : task.code]);
      });
    }

    // Start PicoRuby execution
    Module.picorubyRun();
  }

  global.initPicoRuby = initPicoRuby;

  await initPicoRuby();
})(typeof window !== 'undefined' ? window : this).catch(console.error);
