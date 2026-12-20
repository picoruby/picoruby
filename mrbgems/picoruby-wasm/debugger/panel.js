// PicoRuby.WASM Debugger - DevTools panel script

class PicoRubyDebugger {
  constructor() {
    this.status = document.getElementById('status');
    this.replOutput = document.getElementById('replOutput');

    // Component debug elements
    this.componentsPanel = document.getElementById('componentsPanel');
    this.componentTree = document.getElementById('componentTree');
    this.componentInspector = document.getElementById('componentInspector');

    // A binding.irb session runs (picoruby-wasm-irb). Its input and output
    // go through window.picorubyIrb of the page.
    this.inIrb = false;
    // The text after the last newline of the session's output: the prompt
    this.irbPrompt = '';
    this.isConnected = false;
    this.irbPollInterval = null;
    this.selectedComponentId = null;
    this.expandedComponents = new Set();
    this.autoRefreshInterval = null;
    this.lastComponentTreeHash = null;
    this.lineNumber = 1;

    // Console input state
    this.currentInputLine = null;
    this.inputEditable = null;
    this.history = [];
    this.historyIndex = -1;

    this.setupEventListeners();
    this.setupResizeHandles();
    this.createInputLine();
    this.checkConnection();
  }

  // -- Console input --

  createInputLine() {
    const line = document.createElement('div');
    line.className = 'repl-current-input';

    const prompt = document.createElement('span');
    prompt.className = 'repl-prompt';
    if (this.inIrb) prompt.classList.add('debug');
    prompt.textContent = this.getPromptText();

    const editable = document.createElement('span');
    editable.className = 'repl-input-editable';
    editable.contentEditable = 'true';
    editable.spellcheck = false;
    editable.autocorrect = 'off';
    editable.autocapitalize = 'off';

    line.appendChild(prompt);
    line.appendChild(editable);
    this.replOutput.appendChild(line);

    this.currentInputLine = line;
    this.inputEditable = editable;

    editable.addEventListener('keydown', (e) => this.handleInputKeydown(e));
    editable.addEventListener('paste', (e) => this.handlePaste(e));
    editable.focus();
  }

  handleInputKeydown(e) {
    if (e.key === 'Enter') {
      e.preventDefault();
      this.submitInput(this.inputEditable.textContent);
    } else if (e.key === 'ArrowUp') {
      e.preventDefault();
      this.historyBack();
    } else if (e.key === 'ArrowDown') {
      e.preventDefault();
      this.historyForward();
    }
  }

  handlePaste(e) {
    e.preventDefault();
    const text = e.clipboardData.getData('text/plain');
    document.execCommand('insertText', false, text);
  }

  historyBack() {
    if (this.history.length === 0) return;
    if (this.historyIndex < this.history.length - 1) this.historyIndex++;
    this.inputEditable.textContent =
      this.history[this.history.length - 1 - this.historyIndex];
    this.moveCursorToEnd();
  }

  historyForward() {
    if (this.historyIndex <= 0) {
      this.historyIndex = -1;
      this.inputEditable.textContent = '';
      return;
    }
    this.historyIndex--;
    this.inputEditable.textContent =
      this.history[this.history.length - 1 - this.historyIndex];
    this.moveCursorToEnd();
  }

  moveCursorToEnd() {
    const range = document.createRange();
    const sel = window.getSelection();
    range.selectNodeContents(this.inputEditable);
    range.collapse(false);
    sel.removeAllRanges();
    sel.addRange(range);
  }

  submitInput(code) {
    // Freeze the current input line
    const promptText = this.getPromptText();
    const frozenEntry = this.currentInputLine;
    frozenEntry.className = 'repl-entry';
    frozenEntry.innerHTML =
      `<div class="repl-input-line">${this.escapeHtml(promptText)}${this.escapeHtml(code)}</div>`;

    if (code.trim()) {
      this.history.push(code);
      this.historyIndex = -1;
    }

    // In a binding.irb session, IRB reads every line, an empty one too,
    // and writes the next prompt
    if (this.inIrb) {
      this.irbPrompt = '';
      this.createInputLine();
      this.clearEmptyState();
      this.replOutput.scrollTop = this.replOutput.scrollHeight;
      this.sendIrbInput(code);
      return;
    }

    this.lineNumber++;

    // Create new input line at bottom
    this.createInputLine();
    this.updatePrompt();
    this.clearEmptyState();
    this.replOutput.scrollTop = this.replOutput.scrollHeight;

    if (!code.trim()) return;

    this.evalInPage(`
      (function() {
        if (typeof window.picorubyModule === 'undefined') {
          return { error: 'PicoRuby not available' };
        }
        try {
          const jsonStr = window.picorubyModule.ccall(
            'mrb_eval_string', 'string', ['string'], [${JSON.stringify(code)}]);
          return JSON.parse(jsonStr);
        } catch(e) {
          return { error: e.toString() };
        }
      })()
    `).then(response => {
      if (response.error) {
        const errorLine = document.createElement('div');
        errorLine.className = 'repl-error';
        errorLine.textContent = response.error;
        frozenEntry.appendChild(errorLine);
      } else {
        const row = document.createElement('div');
        row.className = 'repl-output-row';

        const outputLine = document.createElement('div');
        outputLine.className = 'repl-output-line';
        outputLine.textContent = '=> ' + response.result;

        const inputLine = frozenEntry.querySelector('.repl-input-line');
        const copyText = (inputLine ? inputLine.textContent : '') +
                         '\n=> ' + response.result;
        const copyBtn = document.createElement('button');
        copyBtn.className = 'copy-btn';
        copyBtn.textContent = 'Copy';
        copyBtn.addEventListener('click', (e) => {
          e.stopPropagation();
          this.copyToClipboard(copyText, copyBtn);
        });

        row.appendChild(outputLine);
        row.appendChild(copyBtn);
        frozenEntry.appendChild(row);
      }
      this.replOutput.scrollTop = this.replOutput.scrollHeight;
    }).catch(err => {
      const errorLine = document.createElement('div');
      errorLine.className = 'repl-error';
      errorLine.textContent = 'DevTools error: ' + err.message;
      frozenEntry.appendChild(errorLine);
      this.replOutput.scrollTop = this.replOutput.scrollHeight;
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

  setupEventListeners() {
    // Click anywhere in the output area focuses the input
    this.replOutput.addEventListener('click', () => {
      if (this.inputEditable &&
          this.inputEditable.contentEditable !== 'false') {
        this.inputEditable.focus();
        this.moveCursorToEnd();
      }
    });
  }

  checkConnection() {
    this.evalInPage('typeof window.picorubyModule')
      .then(result => {
        if (result === 'undefined') {
          this.updateStatus('PicoRuby Module not found');
          return;
        }

        return this.evalInPage(
          'typeof window.picorubyModule._mrb_eval_string'
        ).then(apiResult => {
          if (apiResult === 'undefined') {
            this.updateStatus('Release build detected — use a debug PicoRuby.wasm package');
            this.appendReplInfo(
              'This page uses a release build of PicoRuby.WASM.\n' +
              'The debug API is not available.\n' +
              'Switch to @picoruby/wasm-wasi@X.Y.Z-debug or @picoruby/wasm-wasi@head-debug to use the debugger.'
            );
            return;
          }

          this.isConnected = true;
          this.updateStatus('Connected to PicoRuby');
          this.startIrbPolling();
          this.checkComponentDebugMode();
        });
      })
      .catch(err => {
        console.error('Connection check error:', err);
        this.updateStatus('Error: ' + err.message);
      });
  }

  // -- binding.irb session --

  startIrbPolling() {
    if (this.irbPollInterval) return;

    this.irbPollInterval = setInterval(() => {
      this.pollIrb();
    }, 200);
  }

  stopIrbPolling() {
    if (this.irbPollInterval) {
      clearInterval(this.irbPollInterval);
      this.irbPollInterval = null;
    }
  }

  // Takes the output of the session. This reads window.picorubyIrb only
  // and calls nothing of the wasm module.
  pollIrb() {
    this.evalInPage(`
      (function() {
        const io = window.picorubyIrb;
        if (!io) return { active: false, output: '' };
        return { active: io.active === true, output: io.output.splice(0).join('') };
      })()
    `).then(state => {
      if (!state) return;
      if (state.active && !this.inIrb) this.enterIrbMode();
      // A session can start and end between two polls: show its output
      if (state.output) this.appendIrbOutput(state.output);
      if (!state.active && (this.inIrb || this.irbPrompt)) this.exitIrbMode();
    }).catch(() => {});
  }

  // Sends the lines of code to IRB
  sendIrbInput(code) {
    const lines = code.split('\n');
    this.evalInPage(`
      (function() {
        const io = window.picorubyIrb;
        if (!io || io.active !== true) return false;
        for (const line of ${JSON.stringify(lines)}) io.input.push(line);
        return true;
      })()
    `).then(sent => {
      if (sent) {
        // IRB answers in some milliseconds: do not wait for the next poll
        setTimeout(() => this.pollIrb(), 50);
      } else {
        this.appendReplError('No binding.irb session runs');
      }
    }).catch(err => {
      this.appendReplError('DevTools error: ' + err.message);
    });
  }

  // Shows the text up to the last newline, and keeps the rest (the
  // prompt) as the prompt of the input line
  appendIrbOutput(text) {
    const buf = this.irbPrompt + text;
    const idx = buf.lastIndexOf('\n');
    if (0 <= idx) {
      this.appendIrbText(buf.slice(0, idx));
    }
    this.irbPrompt = buf.slice(idx + 1);
    this.updatePrompt();
    this.replOutput.scrollTop = this.replOutput.scrollHeight;
  }

  appendIrbText(text) {
    this.clearEmptyState();
    const div = document.createElement('div');
    div.className = 'repl-irb-output';
    div.textContent = text;
    this.replOutput.insertBefore(div, this.currentInputLine);
  }

  enterIrbMode() {
    this.inIrb = true;
    this.irbPrompt = '';
    this.updatePrompt();
    this.updateStatus('binding.irb: type exit to resume the program', true);
    if (this.inputEditable) {
      this.inputEditable.focus();
      this.moveCursorToEnd();
    }
  }

  exitIrbMode() {
    if (this.irbPrompt) this.appendIrbText(this.irbPrompt);
    this.inIrb = false;
    this.irbPrompt = '';
    this.updatePrompt();
    this.updateStatus('Connected to PicoRuby');
    this.replOutput.scrollTop = this.replOutput.scrollHeight;
  }

  // -- REPL --

  getPromptText() {
    if (this.inIrb) return this.irbPrompt;
    const num = String(this.lineNumber).padStart(3, '0');
    return `irb:${num}> `;
  }

  updatePrompt() {
    if (!this.currentInputLine) return;
    const prompt = this.currentInputLine.querySelector('.repl-prompt');
    if (!prompt) return;
    prompt.textContent = this.getPromptText();
    if (this.inIrb) {
      prompt.classList.add('debug');
    } else {
      prompt.classList.remove('debug');
    }
  }

  // -- Helper methods --

  appendReplInfo(message) {
    this.clearEmptyState();
    const div = document.createElement('div');
    div.className = 'repl-info';
    div.textContent = message;
    this.replOutput.insertBefore(div, this.currentInputLine);
    this.replOutput.scrollTop = this.replOutput.scrollHeight;
  }

  appendReplError(message) {
    this.clearEmptyState();
    const div = document.createElement('div');
    div.className = 'repl-error';
    div.textContent = message;
    this.replOutput.insertBefore(div, this.currentInputLine);
    this.replOutput.scrollTop = this.replOutput.scrollHeight;
  }

  clearEmptyState() {
    const empty = this.replOutput.querySelector('.empty-state');
    if (empty) empty.remove();
  }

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

  copyToClipboard(text, btn) {
    const done = () => {
      btn.textContent = 'Copied!';
      btn.classList.add('copied');
      setTimeout(() => {
        btn.textContent = 'Copy';
        btn.classList.remove('copied');
      }, 1500);
    };

    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(text).then(done).catch(() => {
        this.copyFallback(text);
        done();
      });
    } else {
      this.copyFallback(text);
      done();
    }
  }

  copyFallback(text) {
    const ta = document.createElement('textarea');
    ta.value = text;
    ta.style.position = 'fixed';
    ta.style.opacity = '0';
    document.body.appendChild(ta);
    ta.select();
    document.execCommand('copy');
    document.body.removeChild(ta);
  }

  // -- Component Debug Mode (Funicular) --

  checkComponentDebugMode() {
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
      if (result.available) {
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
