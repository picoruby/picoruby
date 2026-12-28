# Binding#irb of the wasm debug build: IRB of CRuby with Reline on the
# binding, in the terminal (xterm.js) of the DevTools panel of the
# debugger. The bytes of the terminal go through globalThis.picorubyIrb,
# the JavaScript object that the panel reads and writes:
#
#   active   true while a session runs
#   session  the number of the session: each session takes the next one
#   input    an Array of the keys that the terminal sent, each an object
#            {session: the number of the session the panel saw, data: a
#            string}; a session takes the ones with its own number only
#   output   an Array of strings for the terminal: the panel takes them
#   rows     the size of the terminal: the panel sets them
#   cols
#   waiting  the number of binding.irb calls that wait for the session
#   panelSeen  the time of the last read of the panel (Date.now)
#
# The session runs in the task that called binding.irb. While Reline
# waits for a key, the task sleeps, and the other tasks and the page go
# on. One session runs at a time: a binding.irb of another task waits
# until the session ends, and a binding.irb in the session's own task
# returns nil at once. The output of the session's task goes to the
# terminal, and that of the other tasks to the console of the page
# (Terminal::Route). When no panel reads picorubyIrb, a binding.irb
# writes a warning in the console of the page and waits all the same.
# Where the task cannot wait (WasmIRB.waitable? of src/wasm_irb.c), a
# binding.irb raises RuntimeError.
#
# The first session fetches the Ruby files of IRB and its gems, the gems
# of WasmIRB::LOCKFILE, from irb-gems.json beside picoruby.js (`rake
# wasm:irb_gems` makes it), and writes them in the file system of the
# module. WasmIRB::LOCKFILE, the Gemfile.lock of picoruby-bin-picoirb,
# comes from a file that mrbgem.rake writes.

module WasmIRB
  # The time between two looks at the input, in milliseconds
  POLL_MS = 10
  # The time between two looks at a running session, in milliseconds
  WAIT_MS = 50
  # The time after which a binding.irb that no panel reads gives a
  # warning, in milliseconds
  PANEL_MS = 1000
  # The file in the gem directory while install_gems writes the gems
  INSTALLING = ".wasm_irb_installing"

  @gem_path = ["/picoruby/gems"]
  @gems_url = nil
  @owner = nil
  @input_method = nil

  class << self
    # The directories that have the gems of the lock. When the first one
    # does not exist, or has INSTALLING of an install that stopped, setup
    # fetches the gems into it from gems_url.
    attr_accessor :gem_path
    # The URL of irb-gems.json, in place of the one beside picoruby.js
    attr_writer :gems_url

    # Puts the gems of the lock on $LOAD_PATH, loads IRB and Reline, and
    # returns the class of the input method. Raises LoadError, with one
    # line for each part of the message, when the gems cannot be loaded.
    def setup
      input_method = @input_method
      return input_method if input_method
      dir = @gem_path[0]
      if dir && (!File.directory?(dir) || File.exist?("#{dir}/#{INSTALLING}"))
        install_gems(dir)
      end
      lock = Gem::Lockfile.parse(LOCKFILE)
      skipped = Gem.skipped_specs.size
      Gem.setup(lock, @gem_path, strict: false)
      missing = Gem.skipped_specs[skipped, Gem.skipped_specs.size - skipped] || []
      unless missing.empty?
        raise LoadError, [
          "these gems are not installed: #{missing.join(", ")}",
          "looked in: #{@gem_path.join(":")}",
          "set WasmIRB.gem_path to the directories that have them"
        ].join("\n")
      end
      prism = lock.specs["prism"]
      if prism && prism.version != Prism::VERSION
        raise LoadError, [
          "the lock has prism #{prism.version}, but this PicoRuby compiles Prism #{Prism::VERSION}",
          "the Ruby files of prism must be of the same version as its C sources"
        ].join("\n")
      end
      require "irb"
      require "reline"
      # IRB::RelineInputMethod opens STDIN and STDOUT, and its gets gives
      # them to Reline each time: the subclass puts the terminal in their
      # place
      klass = Class.new(IRB::RelineInputMethod)
      klass.include(TerminalInputMethod)
      @input_method = klass
    end

    # The URL of the file of the gems of IRB: irb-gems.json beside
    # picoruby.js, whose directory init.iife.js puts in
    # Module.picorubyBaseURL. A page that makes the module itself, with no
    # init.iife.js, can give Module.locateFile to find picoruby.wasm: it
    # finds irb-gems.json the same way.
    def gems_url
      url = @gems_url
      return url if url
      name = "irb-gems.json"
      mod = JS.global[:picorubyModule]
      return name unless mod.is_a?(JS::Object)
      base = mod[:picorubyBaseURL]
      return "#{base}#{name}" if base.is_a?(String)
      locate = mod[:locateFile]
      return locate.call(name, "").to_s if locate.is_a?(JS::Function)
      name
    end

    # Fetches the file of the gems of IRB, a JSON object of the path of
    # each file under the gem directory and its text, and writes the files
    # in dir. The task waits for the fetch; JSON.parse of JavaScript reads
    # the text, much faster than a parser in Ruby. The file INSTALLING in
    # dir stays while the files are written: when a write fails, the next
    # setup writes them again.
    def install_gems(dir)
      url = gems_url
      text = nil #: String?
      failure = nil
      begin
        JS.global.fetch(url) do |response|
          status = response[:status]
          if status == 200
            text = response.to_binary
          else
            failure = "HTTP status #{status}"
          end
        end
      rescue => e
        failure = e.message
      end
      unless text
        raise LoadError, [
          "could not fetch the gems of IRB from #{url} (#{failure})",
          "set WasmIRB.gems_url to the URL of irb-gems.json, or WasmIRB.gem_path to the directories that have the gems"
        ].join("\n")
      end
      json = JS.global[:JSON]
      object = JS.global[:Object]
      return unless json.is_a?(JS::Object) && object.is_a?(JS::Object)
      files = json.parse(text)
      paths = object.keys(files).to_a
      mark = "#{dir}/#{INSTALLING}"
      mkdir_p(dir)
      File.open(mark, "w") { |f| f.write(url) }
      i = 0
      n = paths.size
      while i < n
        path = "#{dir}/#{paths[i]}"
        mkdir_p(File.dirname(path))
        File.open(path, "w") { |f| f.write(files[paths[i]].to_s) }
        i += 1
      end
      File.unlink(mark)
    end

    # The object globalThis.picorubyIrb, made when there is none
    def io
      io = JS.global[:picorubyIrb]
      return io if io.is_a?(JS::Object)
      io = JS.global.create_object
      io[:active] = false
      io[:session] = 0
      io[:input] = JS.global.create_array
      io[:output] = JS.global.create_array
      io[:rows] = 24
      io[:cols] = 80
      io[:waiting] = 0
      JS.global[:picorubyIrb] = io
      io
    end

    # Runs an IRB session on binding. Returns nil at once when the session
    # of this task runs already; waits while a session of another task
    # runs. Raises RuntimeError where the code cannot wait for the keys
    # (WasmIRB.waitable? is false).
    def start(binding, show_code)
      task = Task.current
      owner = @owner
      return nil if owner && owner.equal?(task)
      unless waitable?
        raise RuntimeError, [
          "binding.irb cannot wait here: in a block that a C method calls (such as Array#sort { }),",
          "in a listener with sync: true, or outside a task",
          "call binding.irb before or after it"
        ].join("\n")
      end
      warn_without_panel(binding)
      wait_for_session(task) unless take_session(task)
      begin
        session(binding, show_code)
      ensure
        @owner = nil
      end
      nil
    end

    # Starts an IRB session on TOPLEVEL_BINDING in a new task, unless a
    # session runs. The panel calls this when Enter is pressed outside a
    # session. A failure goes to the terminal.
    def start_toplevel
      return false if @owner
      Task.new do
        begin
          WasmIRB.start(TOPLEVEL_BINDING, false)
        rescue Exception => e
          output = WasmIRB.io[:output]
          if output.is_a?(JS::Object)
            output.push("#{e.class}: #{e.message}\n")
          end
        end
      end
      true
    end

    # A number of JavaScript as an Integer, or default for anything else
    def js_int(value, default)
      return value if value.is_a?(Integer)
      return value.to_i if value.is_a?(Float)
      default
    end

    # The size of the terminal that the panel set
    def winsize(js)
      [js_int(js[:rows], 24), js_int(js[:cols], 80)]
    end

    # Writes a warning in the console of the page when no panel reads
    # picorubyIrb in PANEL_MS: the panel of the debugger 0.3.0 or later
    # writes the time in panelSeen at each read. Another task looks, so
    # that the session does not wait for it.
    private def warn_without_panel(binding)
      js = io
      seen = js[:panelSeen]
      location = binding.source_location
      where = location ? " at #{location[0]}:#{location[1]}" : ""
      Task.new do
        sleep_ms PANEL_MS
        console = JS.global[:console]
        if js[:panelSeen] == seen && console.is_a?(JS::Object)
          console.warn(
            "binding.irb#{where} waits for IRB in the PicoRuby debugger 0.3.0 or later.\n" \
            "Open the PicoRuby panel in DevTools."
          )
        end
      end
    end

    # Takes the session for task when no task has it. Returns whether task
    # has it. `@owner ||= task` reads and writes @owner with no point where
    # the VM can switch tasks between them: it switches only at a taken
    # jump, at the entry of a method or a block, and at the return of a C
    # function, and the jump of `||=` is not taken when @owner is nil.
    private def take_session(task)
      (@owner ||= task).equal?(task)
    end

    private def wait_for_session(task)
      js = io
      js[:waiting] = js_int(js[:waiting], 0) + 1
      begin
        sleep_ms WAIT_MS until take_session(task)
      ensure
        js[:waiting] = js_int(js[:waiting], 1) - 1
      end
    end

    private def session(binding, show_code)
      input_method = setup
      path = binding.source_location&.first
      unless IRB.initialized?
        IRB.setup(path, argv: [])
        # IRB.setup takes no prompt and verbose messages, since STDIN is
        # not a TTY: the terminal is one
        IRB.conf[:PROMPT_MODE] = :DEFAULT
        IRB.conf[:VERBOSE] = false
        # Nowhere to save the history in a page
        IRB.conf[:SAVE_HISTORY] = nil
        # ENV of a page has no TERM, from which IRB decides on colors
        IRB.conf[:USE_COLORIZE] = true
      end
      js = io
      # Keys pressed before the session are not for it
      queue = js[:input]
      queue.splice(0) if queue.is_a?(JS::Object)
      # Keys that the panel sends for an earlier session are not for it
      # either: the panel can miss the end of a session and the start of
      # the next between two reads
      number = js_int(js[:session], 0) + 1
      js[:session] = number
      input = Terminal::In.new(js, number)
      out = Terminal::Out.new(js)
      input.out = out
      stdout = $stdout
      stderr = $stderr
      js[:active] = true
      # What the code of the session writes goes to the terminal too; what
      # the other tasks write goes where it went
      task = Task.current
      $stdout = Terminal::Route.new(task, out, stdout)
      $stderr = Terminal::Route.new(task, out, stderr)
      begin
        Reline.input = input
        Reline.output = out
        im = input_method.new(IRB::RegexpCompletor.new, input, out)
        # No ri data in the module: no document dialog, and no document
        # on a perfect match
        Reline.add_dialog_proc(:show_doc, nil)
        Reline.dig_perfect_match_proc = nil
        workspace = IRB::WorkSpace.new(binding)
        out.print(workspace.code_around_binding) if show_code
        irb = IRB::Irb.new(workspace, im, from_binding: true)
        # A script of the page has no file, such as "-e"
        irb.context.irb_path = File.expand_path(path) if path && File.exist?(path)
        irb.run(IRB.conf)
      ensure
        out.drain
        $stdout = stdout
        $stderr = stderr
        js[:active] = false
      end
    end

    private def mkdir_p(dir)
      return if File.directory?(dir)
      mkdir_p(File.dirname(dir))
      Dir.mkdir(dir)
    end
  end

  # The initialize of the input method: WasmIRB.setup includes it in a
  # subclass of IRB::RelineInputMethod, which exists after IRB is loaded
  module TerminalInputMethod
    def initialize(completor, input, out)
      super(completor)
      @stdin = input
      @stdout = out
    end
  end

  # The terminal of the panel as the IO objects that Reline and IRB use
  module Terminal
    # The keys from globalThis.picorubyIrb.input, as bytes. The data of each
    # key is what the terminal sent at once, such as one key or a paste.
    # In takes one data string at a time, and wait_readable(0) looks at
    # the rest of that string only: Reline takes the bytes that are ready
    # after a key for a paste, in which Enter is a newline.
    class In
      def initialize(js, session)
        @js = js
        @session = session
        @bytes = []
        @out = nil
      end

      # The output, which wait_readable drains before it sleeps
      attr_accessor :out

      def wait_readable(timeout = nil)
        @out&.drain
        return (@bytes.empty? ? nil : self) if timeout == 0
        deadline = timeout ? Time.now + timeout : nil
        while true
          fill if @bytes.empty?
          return self unless @bytes.empty?
          return nil if deadline && deadline <= Time.now
          sleep_ms POLL_MS
        end
      end

      def getbyte
        wait_readable
        @bytes.shift
      end

      def getc
        b = getbyte
        b&.chr
      end

      def ungetc(c)
        c.to_s.bytes.reverse_each { |b| @bytes.unshift(b) }
        nil
      end

      def readpartial(maxlen)
        wait_readable
        s = String.new
        while 0 < maxlen && !@bytes.empty?
          s << @bytes.shift.to_i.chr
          maxlen -= 1
        end
        s
      end

      def tty?
        true
      end

      def raw(**)
        yield self
      end

      def raw!(**)
        nil
      end

      def cooked!(**)
        nil
      end

      def winsize
        WasmIRB.winsize(@js)
      end

      def winsize=(_size)
      end

      def external_encoding
        Encoding::UTF_8
      end

      # Takes the next key of the input for this session, if any, and
      # drops the keys for another session before it
      private def fill
        queue = @js[:input]
        return unless queue.is_a?(JS::Object)
        while true
          key = queue.shift
          return unless key.is_a?(JS::Object)
          next unless WasmIRB.js_int(key[:session], 0) == @session
          key[:data].to_s.each_byte { |b| @bytes << b }
          return
        end
      end
    end

    # The text for globalThis.picorubyIrb.output
    class Out < StringIO
      def initialize(js)
        super()
        @js = js
      end

      def write(*args)
        n = super
        drain
        n
      end

      # Moves what was written to the output of the page
      def drain
        text = string
        return if text.empty?
        self.string = ""
        output = @js[:output]
        output.push(text) if output.is_a?(JS::Object)
      end

      def tty?
        true
      end

      def winsize
        WasmIRB.winsize(@js)
      end
    end

    # $stdout and $stderr while a session runs. What the task of the
    # session writes goes to the terminal; what another task writes, such
    # as a block of a timer or an event, goes where it went before the
    # session (the console of the page).
    class Route
      def initialize(task, terminal, before)
        @task = task
        @terminal = terminal
        @before = before
      end

      def write(*args)
        target.write(*args)
      end

      def print(*args)
        target.print(*args)
      end

      def puts(*args)
        target.puts(*args)
      end

      def printf(*args)
        target.printf(*args)
      end

      def putc(c)
        target.putc(c)
      end

      def <<(obj)
        target << obj
        self
      end

      def flush
        target.flush
        self
      end

      def sync
        target.sync
      end

      def sync=(value)
        target.sync = value
      end

      def tty?
        target.tty?
      end

      def isatty
        target.tty?
      end

      def fileno
        @before.fileno
      end

      def winsize
        @terminal.winsize
      end

      # The other methods of an IO, such as set_encoding that IRB calls.
      # The methods above have names of Kernel's private methods (puts,
      # print, ...), which a call with a receiver does not reach here with.
      def method_missing(name, *args, **kw, &block)
        t = target
        return super unless t.respond_to?(name)
        t.__send__(name, *args, **kw, &block)
      end

      def respond_to_missing?(name, include_private = false)
        target.respond_to?(name) || super
      end

      private def target
        Task.current.equal?(@task) ? @terminal : @before
      end
    end
  end

  # Binding#irb. WasmIRB prepends it to Binding, so that it comes before
  # the Binding#irb of IRB, which reads STDIN.
  module BindingIRB
    def irb(show_code: true)
      WasmIRB.start(self, show_code)
    end
  end
end

Binding.prepend(WasmIRB::BindingIRB)
