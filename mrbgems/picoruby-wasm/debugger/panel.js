// PicoRuby.WASM Debugger - DevTools panel script

// The time between two reads of the output of the page, in milliseconds
const POLL_ACTIVE_MS = 20;
const POLL_IDLE_MS = 200;

// How often, and how many times, the panel looks again for the module of a
// page that has none yet: for 30 seconds after the panel opens or the page
// loads
const CONNECT_RETRY_MS = 500;
const CONNECT_TRIES = 60;

// The protocol between this panel and the debug build of the page, as
// mrb_debug_protocol() of picoruby-wasm (src/mruby/debugger.c) returns it
const PROTOCOL = 1;

// The JavaScript that makes window.picorubyIrb of the page, as
// picoruby-wasm-irb (WasmIRB.io) does, when there is none
const ENSURE_IO = `
  if (!window.picorubyIrb) {
    window.picorubyIrb = { active: false, session: 0, input: [], output: [], rows: 24, cols: 80, waiting: 0 };
  }
  const io = window.picorubyIrb;
`;

const IDLE_HINT =
  '\x1b[2mPress Enter to start IRB at the top level.\n' +
  'binding.irb in the program starts IRB here. Type exit to resume the program.\x1b[0m\n';

class PicoRubyDebugger {
  constructor() {
    this.status = document.getElementById('status');
    this.waitingEl = document.getElementById('waiting');
    this.terminalEl = document.getElementById('terminal');

    // Component debug elements
    this.componentsPanel = document.getElementById('componentsPanel');
    this.componentTree = document.getElementById('componentTree');
    this.componentInspector = document.getElementById('componentInspector');

    // An IRB session runs in the page (picoruby-wasm-irb). Its bytes go
    // through window.picorubyIrb of the page.
    this.active = false;
    // The number of the session that the terminal shows. Each key goes
    // with it, and the page drops the keys for another session.
    this.session = 0;
    this.waiting = 0;
    this.isConnected = false;
    this.pollTimer = null;
    // The strings from the terminal that wait for the page, and whether
    // an eval that sends them runs
    this.pendingInput = [];
    this.sending = false;
    this.starting = false;

    this.selectedComponentId = null;
    this.expandedComponents = new Set();
    this.autoRefreshInterval = null;
    this.lastComponentTreeHash = null;

    // The page that the panel works with: a navigation of the inspected
    // tab takes the next number, and an answer for an earlier page is
    // dropped. connectTries counts the looks for the module of the page.
    this.generation = 0;
    this.connectTries = 0;

    this.setupTerminal();
    this.setupResizeHandles();
    this.watchNavigation();
    this.checkConnection();
  }

  // -- Navigation --

  // A navigation of the inspected tab loads another page, maybe with
  // another build or with no PicoRuby: the panel connects again
  watchNavigation() {
    const network = chrome.devtools && chrome.devtools.network;
    if (!network || !network.onNavigated) return;
    network.onNavigated.addListener(() => this.resetForNavigation());
  }

  resetForNavigation() {
    this.generation += 1;
    this.connectTries = 0;
    clearTimeout(this.pollTimer);
    this.pollTimer = null;
    clearInterval(this.autoRefreshInterval);
    this.autoRefreshInterval = null;
    this.isConnected = false;
    this.active = false;
    this.session = 0;
    this.waiting = 0;
    this.pendingInput = [];
    this.starting = false;
    this.selectedComponentId = null;
    this.lastComponentTreeHash = null;
    if (this.componentsPanel) this.componentsPanel.classList.remove('visible');
    const h = document.getElementById('replComponentsHandle');
    if (h) h.classList.add('hidden');
    this.term.reset();
    this.updateWaiting();
    this.updateStatus('Connecting...');
    this.checkConnection();
  }

  // -- Terminal --

  setupTerminal() {
    this.term = new Terminal({
      convertEol: true,
      cursorBlink: true,
      fontFamily: "Menlo, Monaco, 'Courier New', monospace",
      fontSize: 12,
      scrollback: 5000,
      theme: { background: '#1e1e1e', foreground: '#cccccc' }
    });
    this.fitAddon = new FitAddon.FitAddon();
    this.term.loadAddon(this.fitAddon);
    this.term.open(this.terminalEl);
    this.fitAddon.fit();

    // Each string from the terminal goes to the page as it is: one key,
    // or a paste. Reline tells them apart by that.
    this.term.onData((data) => this.handleTerminalData(data));
    this.term.onResize(({ rows, cols }) => this.sendSize(rows, cols));
    new ResizeObserver(() => this.fitAddon.fit()).observe(this.terminalEl);
    this.term.focus();
  }

  handleTerminalData(data) {
    if (!this.isConnected) return;
    if (this.active) {
      this.pendingInput.push(data);
      this.flushInput();
    } else if (data === '\r') {
      this.startToplevel();
    }
  }

  // Sends the strings from the terminal in order, one eval at a time
  flushInput() {
    if (this.sending || this.pendingInput.length === 0) return;
    const strings = this.pendingInput.splice(0);
    const session = this.session;
    this.sending = true;
    this.evalInPage(`
      (function() {
        ${ENSURE_IO}
        for (const s of ${JSON.stringify(strings)}) io.input.push({ session: ${session}, data: s });
        return true;
      })()
    `).catch(() => {}).finally(() => {
      this.sending = false;
      this.flushInput();
    });
  }

  sendSize(rows, cols) {
    this.evalInPage(`
      (function() {
        ${ENSURE_IO}
        io.rows = ${rows};
        io.cols = ${cols};
        return true;
      })()
    `).catch(() => {});
  }

  // Starts IRB on TOPLEVEL_BINDING in a new task of the page
  startToplevel() {
    if (this.starting) return;
    this.starting = true;
    this.term.write('\x1b[2mStarting IRB...\x1b[0m\n');
    this.evalInPage(`
      (function() {
        try {
          const jsonStr = window.picorubyModule.ccall(
            'mrb_eval_string', 'string', ['string'], ['WasmIRB.start_toplevel']);
          return JSON.parse(jsonStr);
        } catch (e) {
          return { error: e.toString() };
        }
      })()
    `).then(response => {
      if (response && response.error) {
        this.term.write(`\x1b[31m${response.error}\x1b[0m\n`);
        this.starting = false;
      }
      // The session starts in some time: the next poll shows it
      setTimeout(() => { this.starting = false; }, 1000);
    }).catch(err => {
      this.term.write(`\x1b[31mDevTools error: ${err.message}\x1b[0m\n`);
      this.starting = false;
    });
  }

  setupResizeHandles() {
    this.setupColResizeHandle(
      document.getElementById('replComponentsHandle'),
      this.componentsPanel,
      150, 600
    );
  }

  setupColResizeHandle(handle, targetEl, minWidth, maxWidth) {
    if (!handle || !targetEl) return;
    handle.addEventListener('mousedown', (e) => {
      const startX = e.clientX;
      const startWidth = targetEl.offsetWidth;
      handle.classList.add('dragging');
      document.body.style.cursor = 'col-resize';
      document.body.style.userSelect = 'none';

      const onMove = (e) => {
        const delta = startX - e.clientX;
        const newWidth = Math.max(minWidth, Math.min(maxWidth || 9999, startWidth + delta));
        targetEl.style.width = newWidth + 'px';
      };
      const onUp = () => {
        handle.classList.remove('dragging');
        document.body.style.cursor = '';
        document.body.style.userSelect = '';
        document.removeEventListener('mousemove', onMove);
        document.removeEventListener('mouseup', onUp);
      };
      document.addEventListener('mousemove', onMove);
      document.addEventListener('mouseup', onUp);
      e.preventDefault();
    });
  }

  checkConnection() {
    const gen = this.generation;
    this.evalInPage('typeof window.picorubyModule')
      .then(result => {
        if (gen !== this.generation) return;
        if (result === 'undefined') {
          this.updateStatus('PicoRuby Module not found');
          // The module comes up after the page loads: look again for a while
          this.retryConnection(gen);
          return;
        }

        return this.evalInPage(
          'typeof window.picorubyModule._mrb_eval_string'
        ).then(apiResult => {
          if (gen !== this.generation) return;
          if (apiResult === 'undefined') {
            this.updateStatus('Release build detected — use a debug PicoRuby.wasm package');
            this.term.write(
              'This page uses a release build of PicoRuby.WASM.\n' +
              'The debug API is not available.\n' +
              'Switch to @picoruby/wasm-wasi@X.Y.Z-debug or @picoruby/wasm-wasi@head-debug to use the debugger.\n'
            );
            return;
          }

          return this.evalInPage(`
            (function() {
              const m = window.picorubyModule;
              return {
                protocol: typeof m._mrb_debug_protocol === 'function' ? m._mrb_debug_protocol() : null,
                stepDebugger: typeof m._mrb_debug_continue === 'function'
              };
            })()
          `).then(build => {
            if (gen !== this.generation) return;
            const message = this.protocolMessage(build);
            if (message) {
              this.updateStatus(message.status);
              this.term.write(message.text);
              // The older debug builds have the same API for components
              if (build.protocol === null) this.checkComponentDebugMode();
              return;
            }

            this.isConnected = true;
            this.updateStatus('Connected to PicoRuby');
            this.term.write(IDLE_HINT);
            this.sendSize(this.term.rows, this.term.cols);
            this.poll();
            this.checkComponentDebugMode();
          });
        });
      })
      .catch(err => {
        if (gen !== this.generation) return;
        // Right after a navigation the page cannot eval yet ("Operation
        // failed"): look again for a while before telling the error
        if (this.retryConnection(gen)) return;
        console.error('Connection check error:', err);
        this.updateStatus('Error: ' + err.message);
      });
  }

  // Calls checkConnection again after CONNECT_RETRY_MS, unless the panel
  // has looked CONNECT_TRIES times. Returns whether it will.
  retryConnection(gen) {
    if (CONNECT_TRIES <= this.connectTries) return false;
    this.connectTries += 1;
    setTimeout(() => {
      if (gen === this.generation) this.checkConnection();
    }, CONNECT_RETRY_MS);
    return true;
  }

  // The message for a debug build of the page that this panel cannot work
  // with, or null. A debug build without mrb_debug_protocol() is older
  // than the terminal: it has the step debugger of the extension 0.2.
  protocolMessage(build) {
    if (build.protocol === null || build.stepDebugger) {
      return {
        status: 'Older debug build detected: update the PicoRuby.wasm package',
        text:
          'This page uses a debug build of PicoRuby.WASM that is older than the IRB terminal.\n' +
          'binding.irb in this build stops the program, and this debugger cannot resume it.\n' +
          'Switch to @picoruby/wasm-wasi@4.1.0-debug or a later -debug version, or to @picoruby/wasm-wasi@head-debug.\n'
      };
    }
    if (PROTOCOL < build.protocol) {
      return {
        status: 'Newer debug build detected: update the PicoRuby debugger',
        text:
          `This page uses a debug build of PicoRuby.WASM with protocol ${build.protocol}.\n` +
          `This debugger knows protocol ${PROTOCOL}. Update the PicoRuby debugger extension.\n`
      };
    }
    if (build.protocol < PROTOCOL) {
      return {
        status: 'Older debug build detected: update the PicoRuby.wasm package',
        text:
          `This page uses a debug build of PicoRuby.WASM with protocol ${build.protocol}.\n` +
          `This debugger needs protocol ${PROTOCOL}. Update the @picoruby/wasm-wasi package.\n`
      };
    }
    return null;
  }

  // -- IRB session --

  // Takes the output of the page and schedules the next poll. This reads
  // and writes window.picorubyIrb only, and calls nothing of the wasm
  // module. panelSeen tells picoruby-wasm-irb that a panel reads it.
  poll() {
    const gen = this.generation;
    this.evalInPage(`
      (function() {
        ${ENSURE_IO}
        io.panelSeen = Date.now();
        return {
          active: io.active === true,
          session: io.session || 0,
          output: io.output.splice(0).join(''),
          waiting: io.waiting || 0
        };
      })()
    `).then(state => {
      if (!state || gen !== this.generation) return;
      // A session can end and the next can start between two polls
      if (state.active && this.active && state.session !== this.session) {
        this.nextSession(state.session);
      }
      if (state.active && !this.active) this.enterSession(state.session);
      // A session can start and end between two polls: show its output
      if (state.output) this.term.write(state.output);
      if (!state.active && this.active) this.exitSession();
      if (state.waiting !== this.waiting) {
        this.waiting = state.waiting;
        this.updateSessionStatus();
      }
    }).catch(() => {}).finally(() => {
      // A navigation stopped this poll, and checkConnection starts another
      if (gen !== this.generation) return;
      const ms = this.active ? POLL_ACTIVE_MS : POLL_IDLE_MS;
      this.pollTimer = setTimeout(() => this.poll(), ms);
    });
  }

  enterSession(session) {
    this.active = true;
    this.session = session;
    this.starting = false;
    this.updateSessionStatus();
    this.term.focus();
  }

  // The keys not sent yet were for the session that ended
  nextSession(session) {
    this.session = session;
    this.pendingInput = [];
    this.updateSessionStatus();
  }

  exitSession() {
    this.active = false;
    this.pendingInput = [];
    this.term.write('\n' + IDLE_HINT);
    this.updateSessionStatus();
  }

  updateSessionStatus() {
    this.updateWaiting();
    if (!this.active) {
      this.updateStatus('Connected to PicoRuby');
      return;
    }
    this.updateStatus('IRB: type exit to resume the program', true);
  }

  // The badge at the right end of the toolbar: the number of binding.irb
  // calls that wait for the session, shown only when there are any
  updateWaiting() {
    if (!this.waitingEl) return;
    if (0 < this.waiting) {
      this.waitingEl.textContent = `${this.waiting} binding.irb waiting`;
      this.waitingEl.title = 'Type exit to end this session. The next binding.irb starts then.';
      this.waitingEl.hidden = false;
    } else {
      this.waitingEl.hidden = true;
    }
  }

  // -- Helper methods --

  updateStatus(message, paused) {
    this.status.textContent = message;
    if (paused) {
      this.status.classList.add('paused');
    } else {
      this.status.classList.remove('paused');
    }
  }

  evalInPage(code) {
    return new Promise((resolve, reject) => {
      try {
        chrome.devtools.inspectedWindow.eval(code, (result, exceptionInfo) => {
          if (exceptionInfo) {
            reject(new Error(exceptionInfo.description || 'Eval failed'));
          } else {
            resolve(result);
          }
        });
      } catch (err) {
        reject(err);
      }
    });
  }

  escapeHtml(text) {
    if (typeof text !== 'string') return '';
    const div = document.createElement('div');
    div.textContent = text;
    return div.innerHTML;
  }

  // -- Component Debug Mode (Funicular) --

  checkComponentDebugMode() {
    const gen = this.generation;
    this.evalInPage(`
      (function() {
        if (typeof window.picorubyModule === 'undefined') return { available: false };
        const Module = window.picorubyModule;
        try {
          const code = "global_variables.include?(:$__funicular_debug__) ? 'enabled' : 'disabled'";
          const jsonStr = Module.ccall('mrb_eval_string', 'string', ['string'], [code]);
          const result = JSON.parse(jsonStr);
          return { available: result.result === '"enabled"' };
        } catch(e) {
          return { available: false };
        }
      })()
    `).then(result => {
      if (gen === this.generation && result.available) {
        this.enableComponentDebug();
      }
    }).catch(() => {});
  }

  enableComponentDebug() {
    if (!this.componentsPanel) return;
    this.componentsPanel.classList.add('visible');
    const h = document.getElementById('replComponentsHandle');
    if (h) h.classList.remove('hidden');
    setTimeout(() => {
      this.refreshComponents();
      this.startComponentAutoRefresh();
    }, 100);
  }

  startComponentAutoRefresh() {
    if (this.autoRefreshInterval) {
      clearInterval(this.autoRefreshInterval);
    }
    this.autoRefreshInterval = setInterval(() => {
      this.checkAndRefreshComponents();
    }, 500);
  }

  checkAndRefreshComponents() {
    this.evalInPage(`
      (function() {
        try {
          const Module = window.picorubyModule;
          if (!Module || typeof Module.ccall !== 'function') return null;
          return Module.ccall('mrb_get_component_debug_info', 'string',
                              ['string'], ['component_tree']);
        } catch (e) {
          return null;
        }
      })()
    `).then(response => {
      if (!response) return;

      const currentHash = this.simpleHash(response);
      if (this.lastComponentTreeHash !== null &&
          this.lastComponentTreeHash !== currentHash) {
        this.getComponentTree();
      }
      this.lastComponentTreeHash = currentHash;
    }).catch(() => {});
  }

  simpleHash(str) {
    let hash = 0;
    for (let i = 0; i < str.length; i++) {
      const c = str.charCodeAt(i);
      hash = ((hash << 5) - hash) + c;
      hash = hash & hash;
    }
    return hash;
  }

  refreshComponents() {
    if (!this.componentsPanel ||
        !this.componentsPanel.classList.contains('visible')) {
      return;
    }
    this.getComponentTree();
  }

  getComponentTree() {
    this.evalInPage(`
      (function() {
        const Module = window.picorubyModule;
        const jsonStr = Module.ccall('mrb_get_component_debug_info', 'string',
                                     ['string'], ['component_tree']);
        return JSON.parse(jsonStr);
      })()
    `).then(response => {
      if (!response.error) {
        const components = typeof response.result === 'string'
          ? JSON.parse(response.result)
          : response.result;
        this.displayComponentTree(components);
      }
    }).catch(() => {});
  }

  displayComponentTree(components) {
    if (!this.componentTree) return;

    if (!components || components.length === 0) {
      this.componentTree.innerHTML = '<div class="empty-state">No components</div>';
      return;
    }

    const componentMap = {};
    components.forEach(comp => { componentMap[comp.id] = comp; });

    const allChildIds = new Set();
    components.forEach(comp => {
      if (comp.children) {
        comp.children.forEach(childId => allChildIds.add(childId));
      }
    });

    const rootComponents = components.filter(comp => !allChildIds.has(comp.id));

    const renderComponent = (comp, depth) => {
      depth = depth || 0;
      const hasChildren = comp.children && comp.children.length > 0;
      const isExpanded = this.expandedComponents.has(comp.id);
      const isSelected = comp.id === this.selectedComponentId;

      let html = `
        <div class="component-item ${isSelected ? 'selected' : ''}"
             data-component-id="${comp.id}"
             style="padding-left: ${depth * 20}px;">
          ${hasChildren
            ? `<span class="tree-toggle ${isExpanded ? 'expanded' : ''}"
                     data-component-id="${comp.id}">${isExpanded ? '\u25BC' : '\u25B6'}</span>`
            : '<span class="tree-spacer"></span>'}
          <span class="component-class">${this.escapeHtml(comp.class)}</span>
          <span class="component-id">#${comp.id}</span>
          ${comp.mounted
            ? '<span class="component-status">\u25CF</span>'
            : '<span class="component-status-unmounted">\u25CB</span>'}
        </div>`;

      if (hasChildren && isExpanded) {
        comp.children.forEach(childId => {
          const child = componentMap[childId];
          if (child) html += renderComponent(child, depth + 1);
        });
      }
      return html;
    };

    this.componentTree.innerHTML = rootComponents
      .map(comp => renderComponent(comp)).join('');

    // Event listeners for component items
    this.componentTree.querySelectorAll('.component-item').forEach(item => {
      item.addEventListener('click', (e) => {
        if (e.target.classList.contains('tree-toggle')) return;
        const componentId = parseInt(item.dataset.componentId);
        this.selectComponent(componentId, components);
      });
    });

    this.componentTree.querySelectorAll('.tree-toggle').forEach(toggle => {
      toggle.addEventListener('click', (e) => {
        e.stopPropagation();
        const componentId = parseInt(toggle.dataset.componentId);
        if (this.expandedComponents.has(componentId)) {
          this.expandedComponents.delete(componentId);
        } else {
          this.expandedComponents.add(componentId);
        }
        this.getComponentTree();
      });
    });
  }

  selectComponent(componentId, components) {
    if (this.selectedComponentId === componentId) {
      this.selectedComponentId = null;
      this.componentInspector.innerHTML =
        '<div class="empty-state">Select a component</div>';
      this.getComponentTree();
      return;
    }

    this.selectedComponentId = componentId;
    const component = components.find(c => c.id === componentId);
    if (component && component.children && component.children.length > 0) {
      this.expandedComponents.add(componentId);
    }

    this.inspectComponent(componentId);
    this.getComponentTree();
  }

  inspectComponent(componentId) {
    this.evalInPage(`
      (function() {
        try {
          const Module = window.picorubyModule;
          const jsonStr = Module.ccall('mrb_get_component_state_by_id', 'string',
                                       ['number'], [${componentId}]);
          return JSON.parse(jsonStr);
        } catch(e) {
          return { error: e.toString() };
        }
      })()
    `).then(response => {
      if (response && !response.error) {
        this.displayComponentState(componentId, response.result || response);
      } else {
        this.componentInspector.innerHTML =
          '<div class="empty-state">Error loading component data</div>';
      }
    }).catch(() => {
      this.componentInspector.innerHTML =
        '<div class="empty-state">Error loading component data</div>';
    });
  }

  displayComponentState(componentId, data) {
    if (!this.componentInspector) return;

    const stateEntries = Object.entries(data.state || {});
    const ivarEntries = Object.entries(data.ivars || {});

    let html = `<div style="padding: 4px;"><strong>Component #${componentId}</strong>`;

    if (stateEntries.length > 0) {
      html += '<div class="inspector-section">State</div>';
      stateEntries.forEach(([key, value]) => {
        html += `
          <div class="variable-item">
            <span class="variable-name">${this.escapeHtml(key)}</span>
            <span class="variable-sep">=</span>
            <span class="variable-value">${this.escapeHtml(value)}</span>
          </div>`;
      });
    }

    if (ivarEntries.length > 0) {
      html += '<div class="inspector-section">Instance Variables</div>';
      ivarEntries.forEach(([key, value]) => {
        html += `
          <div class="variable-item">
            <span class="variable-name">${this.escapeHtml(key)}</span>
            <span class="variable-sep">=</span>
            <span class="variable-value">${this.escapeHtml(value)}</span>
          </div>`;
      });
    }

    html += '</div>';
    this.componentInspector.innerHTML = html;
  }
}

const picorubyDebugger = new PicoRubyDebugger();
