# Binding#irb of the wasm debug build: IRB of CRuby on the binding. Its
# input and output go through globalThis.picorubyIrb, the JavaScript
# object that the DevTools panel of the debugger reads and writes:
#
#   active  true while a session runs
#   input   an Array of lines for IRB to read: the panel pushes them
#   output  an Array of text that IRB wrote: the panel takes it
#
# The session runs in the task that called binding.irb. While IRB waits
# for a line, the task sleeps, and the other tasks and the page go on.
#
# The first session fetches the Ruby files of IRB and its gems, the gems
# of WasmIRB::LOCKFILE, from irb-gems.json beside picoruby.js (`rake
# wasm:irb_gems` makes it), and writes them in the file system of the
# module. WasmIRB::LOCKFILE, the Gemfile.lock of picoruby-bin-picoirb,
# comes from a file that mrbgem.rake writes.

module WasmIRB
  # The time between two looks at the input, in milliseconds
  POLL_MS = 20

  @gem_path = ["/picoruby/gems"]
  @gems_url = nil
  @active = false

  class << self
    # The directories that have the gems of the lock. When the first one
    # does not exist, setup fetches the gems into it from gems_url.
    attr_accessor :gem_path
    # The URL of irb-gems.json, in place of the one beside picoruby.js
    attr_writer :gems_url

    # Puts the gems of the lock on $LOAD_PATH, loads IRB, and returns the
    # class of the input method. Raises LoadError, with one line for each
    # part of the message, when the gems cannot be loaded.
    def setup
      input_method = @input_method
      return input_method if input_method
      dir = @gem_path[0]
      install_gems(dir) if dir && !File.directory?(dir)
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
      klass = Class.new(IRB::InputMethod)
      klass.include(Input)
      @input_method = klass
    end

    # The URL of the file of the gems of IRB: irb-gems.json beside
    # picoruby.js, whose directory init.iife.js puts in
    # Module.picorubyBaseURL
    def gems_url
      url = @gems_url
      return url if url
      mod = JS.global[:picorubyModule]
      base = mod.is_a?(JS::Object) ? mod[:picorubyBaseURL] : nil
      "#{base}irb-gems.json"
    end

    # Fetches the file of the gems of IRB, a JSON object of the path of
    # each file under the gem directory and its text, and writes the files
    # in dir. The task waits for the fetch; JSON.parse of JavaScript reads
    # the text, much faster than a parser in Ruby.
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
      i = 0
      n = paths.size
      while i < n
        path = "#{dir}/#{paths[i]}"
        mkdir_p(File.dirname(path))
        File.open(path, "w") { |f| f.write(files[paths[i]].to_s) }
        i += 1
      end
    end

    # The object globalThis.picorubyIrb, made when there is none
    def io
      io = JS.global[:picorubyIrb]
      return io if io.is_a?(JS::Object)
      io = JS.global.create_object
      io[:active] = false
      io[:input] = JS.global.create_array
      io[:output] = JS.global.create_array
      JS.global[:picorubyIrb] = io
      io
    end

    # Runs an IRB session on binding. Returns nil at once when a session
    # runs already, as the panel has one input and one output.
    def start(binding, show_code)
      return nil if @active
      # Set before setup, which can wait for the gems: a binding.irb of
      # another task meanwhile returns nil too
      @active = true
      begin
        input_method = setup
        path = binding.source_location&.first
        unless IRB.initialized?
          IRB.setup(path, argv: [])
          # IRB.setup takes no prompt and verbose messages, since STDIN is
          # not a TTY: the panel shows a prompt and no such messages
          IRB.conf[:PROMPT_MODE] = :DEFAULT
          IRB.conf[:VERBOSE] = false
        end
        js = io
        out = StringIO.new
        stdout = $stdout
        stderr = $stderr
        js[:active] = true
        # What the code of the session writes goes to the panel too
        $stdout = out
        $stderr = out
        begin
          workspace = IRB::WorkSpace.new(binding)
          out.print(workspace.code_around_binding) if show_code
          irb = IRB::Irb.new(workspace, input_method.new(js, out), from_binding: true)
          irb.context.irb_path = File.expand_path(path) if path
          irb.run(IRB.conf)
        ensure
          flush(js, out)
          $stdout = stdout
          $stderr = stderr
          js[:active] = false
        end
      ensure
        @active = false
      end
      nil
    end

    # Moves the text of out to the output of js
    def flush(js, out)
      text = out.string
      return if text.empty?
      output = js[:output]
      output.push(text) if output.is_a?(JS::Object)
      out.string = ""
    end

    private def mkdir_p(dir)
      return if File.directory?(dir)
      mkdir_p(File.dirname(dir))
      Dir.mkdir(dir)
    end
  end

  # The methods of the input method of IRB. WasmIRB.setup puts them on a
  # subclass of IRB::InputMethod, which exists after IRB is loaded.
  module Input
    def initialize(js, out)
      @js = js
      @out = out
      @prompt = ""
      @line_no = 0
      @line = []
    end

    # Writes the prompt and waits for a line. The panel shows the line
    # after the prompt itself.
    def gets
      @out.print(@prompt)
      WasmIRB.flush(@js, @out)
      line = next_line
      while line.nil?
        sleep_ms POLL_MS
        line = next_line
      end
      line = line.to_s
      line += "\n" unless line.end_with?("\n")
      @line[@line_no += 1] = line
    end

    def eof?
      false
    end

    def readable_after_eof?
      true
    end

    def prompting?
      true
    end

    def line(line_no)
      @line[line_no]
    end

    def encoding
      Encoding::UTF_8
    end

    def inspect
      "WasmIRB input method"
    end

    # The first line of the input, taken from it, or nil when there is none
    private def next_line
      input = @js[:input]
      input.is_a?(JS::Object) ? input.shift : nil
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
