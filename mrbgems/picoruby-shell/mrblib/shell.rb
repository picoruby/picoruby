require "env"
require "io/console"
require "picorubyvm"
require "sandbox"
require "crc"
require "picomodem"
require "machine"
require 'yaml'
begin
  require 'gpio'
  require "littlefs"
  require "vfs"
rescue LoadError
  # ignore. maybe POSIX
  require "dir" if RUBY_ENGINE == 'mruby/c'
end

ARGV = []

class Shell

  DeviceInstances = {}

  # The directory of the system files, which setup_system_files sets: ""
  # on a device, and "#{Dir.pwd}/.r2p2" for r2p2 on POSIX
  SYSTEM_ROOT = [""]

  def self.get_device(type, name)
    key = "#{type}_#{name}".upcase
    DeviceInstances[key] ||= case key
    when 'GPIO_TRIGGER_NMBLE'
      if ENV[key] == false # skip if explicit false
        nil
      else
        GPIO.new((ENV[key] || 22).to_i, GPIO::IN|GPIO::PULL_UP)
      end
    when 'GPIO_LED_BLE', 'GPIO_LED_WIFI'
      begin
        if ENV[key].nil? || ENV[key] == 'cyw43_led'
          CYW43::GPIO.new(CYW43::GPIO::LED_PIN)
        else
          if pin = ENV[key]
            GPIO.new(pin.to_i, GPIO::OUT)
          else
            nil
          end
        end
      rescue NameError
        nil
      end
    else
      nil
    end
  end

  def self.setup_root_volume(device, label: "PicoRuby")
    sleep 1 if device == :sd
    return if VFS.volume_index("/")
    fat = Littlefs.new(device, label: label)
    retry_count = 0
    begin
      VFS.mount(fat, "/")
    rescue => e
      puts e.message
      puts "Try to format the volume..."
      fat.mkfs
      retry_count += 1
      retry if retry_count == 1
      raise e
    end
  end

  # Returns "flawless" or not
  def self.ensure_system_file(path, code, crc)
    if File.file?(path)
      print "Found: #{path}"
      File.open(path, "r") do |f|
        if f.size == code.bytesize && CRC.crc32(f.read) == crc
          puts " ... CRC match, skip writing"
          return true
        end
        print " ... CRC mismatch, "
      end
    else
      print "Not found: #{path}, "
    end
    puts "Writing #{code.bytesize} bytes"
    File.open(path, "w") do |f|
      f.write(code)
    end
    true
  rescue => e
    puts "Failed to save: #{path} (#{e.message})"
    false
  end

  # Write system executables to filesystem when firmware version
  # changes (or on first boot / recovery).
  # Fast path: skip if /etc/ruby-description matches current version.
  # Recovery: delete /etc/ruby-description and reboot to force rewrite.
  def self.setup_system_executables(root)
    desc_file = "#{root}/etc/ruby-description"
    id_file = "#{root}/etc/machine-id"
    unique_id = Machine.unique_id
    if File.file?(desc_file)
      File.open(desc_file, "r") do |f|
        f.read.chomp == RUBY_DESCRIPTION and return
      end
    end
    flawless = true
    while exe = Shell.next_executable
      sleep_ms 3 # For GC.scheduler_driven step
      path = "#{root}#{exe[:path]}"
      unless self.ensure_system_file(path, exe[:code], exe[:crc])
        flawless = false
      end
    end
    unless self.ensure_system_file(id_file, unique_id, CRC.crc32(unique_id))
      flawless = false
    end
    if flawless
      File.open(desc_file, "w") { |f| f.write(RUBY_DESCRIPTION) }
    elsif File.file?(desc_file)
      File.unlink(desc_file)
    end
  end

  def self.setup_system_files(root = nil)
    unless root.nil? || Dir.exist?(root)
      Dir.mkdir(root)
      puts "Created root directory: #{root}"
    end
    $LOAD_PATH.clear
    $LOAD_PATH << "#{root}/lib"
    SYSTEM_ROOT[0] = root.to_s
    if Machine.posix?
      # Kernel#system gives this HOME to a command of the host. A reboot
      # inherits it, and the HOME below too, so the first one stays.
      host_home = ENV['HOME']
      ENV['R2P2_HOST_HOME'] ||= host_home if host_home
    end
    ENV['HOME'] = "#{root}/home"
    bin = "#{root}/bin"
    if Machine.posix?
      # The programs of the host stay on the PATH for Kernel#system. A
      # PATH that a reboot inherits has bin first already.
      host = ENV['PATH'].to_s
      prefix = "#{bin}:"
      if host == bin
        host = ""
      elsif host.start_with?(prefix)
        host = host[prefix.size, host.size - prefix.size].to_s
      end
      ENV['PATH'] = host.empty? ? bin : "#{bin}:#{host}"
    else
      ENV['PATH'] = bin
    end
    ENV['DFU_DIR'] = "#{root}/etc/dfu"
    ENV['WIFI_CONFIG_PATH'] = "#{root}/etc/network/wifi.yml"
    ENV["WIFI_MODULE"] = "none" # possibly overwritten in CYW43.init
    Dir.chdir(root || "/") do
      dirs = %w(bin home etc etc/init.d etc/network etc/dfu var var/log lib)
      di = 0
      while di < dirs.size
        sleep_ms 3 # For GC.scheduler_driven step
        dir = dirs[di]
        unless Dir.exist?(dir)
          puts "Creating directory: #{dir}"
          Dir.mkdir(dir)
        end
        di += 1
      end
      self.setup_system_executables(root || "")
    end
    Dir.chdir ENV['HOME'] || ENV_DEFAULT_HOME

    self.read_config
    require 'network'
  end

  def self.read_config
    config_file = "/etc/config.yml"
    return unless File.file?(config_file)
    # example of `config.yml`:
    #
    # device:
    #   gpio:
    #     trigger_nmble: 22
    #     led_ble: cyw43_led
    #     led_wifi: 23
    # An empty file loads as nil
    config = YAML.load_file(config_file) || {}
    # @type var config: Hash[String, untyped]
    env = config['env']
    if env&.respond_to?(:keys)
      keys = env.keys
      ki = 0
      while ki < keys.size
        key = keys[ki]
        ENV[key.upcase] = env[key].to_s
        ki += 1
      end
    end
    device = config['device']
    if device&.respond_to?(:keys)
      dev_keys = device.keys
      dki = 0
      while dki < dev_keys.size
        type = dev_keys[dki]
        values = device[type]
        if values&.respond_to?(:keys)
          val_keys = values.keys
          vki = 0
          while vki < val_keys.size
            key = val_keys[vki]
            ENV["#{type}_#{key}".upcase] = values[key].to_s
            vki += 1
          end
        end
        dki += 1
      end
    end
  rescue => e
    puts "Failed to load config file: #{config_file}"
    puts "  #{e.message} (#{e.class})"
  end

  def self.bootstrap(file)
    unless File.file?(file)
      puts "File not found: #{file}"
      return false
    end
    puts "Press 's' to skip running #{file}"
    skip = false
    j = 0
    while j < 20
      print "."
      if STDIN.read_nonblock(1) == "s"
        skip = true
        break
      end
      sleep_ms 100
      j += 1
    end
    STDIN.read_nonblock 1024 # discard remaining input
    if skip
      puts "Skip"
      return false
    end
    puts "\nLoading #{file}..."
    load file
    return true
  end

  def self.setup_rtc(rtc)
    require "adafruit_pcf8523"
    begin
      print "Initializing RTC... "
      ENV['TZ'] = "JST-9"
      Machine.set_hwclock(rtc.current_time.to_i)
      Littlefs.unixtime_offset = Time.unixtime_offset
      puts "Available (#{Time.now})"
    rescue => e
      puts "Not available"
      puts "#{e.message} (#{e.class})"
    end
  end

  def self.setup_sdcard(driver)
    begin
      print "Initializing SD card(#{driver.class})... "
      sd = Littlefs.new(:sd, label: "SD", driver: driver)
      sd_mountpoint = "/sd"
      VFS.mount(sd, sd_mountpoint)
      puts "Available at #{sd_mountpoint}"
    rescue => e
      puts "Not available"
      puts "#{e.message} (#{e.class})"
    end
  end

  def self.simple_question(question, &block)
    while true
      print question
      answer = ""
      while true
        case c = STDIN.getch.getbyte(0) || 0
        when 0x0d, 0x0a
          puts
          break
        when 32..126
          answer << c.chr
          print c.chr
        end
      end
      break if block.call(answer)
    end
  end

  def self.find_executable(name)
    if name.start_with?("/")
      return File.file?(name) ? name : nil
    end
    if name.start_with?("./") || name.start_with?("../")
      file = File.expand_path(name, Dir.pwd)
      return File.file?(name) ? name : nil
    end
    posix = Machine.posix?
    paths = ENV['PATH']&.split(posix ? ":" : ";")
    if paths
      root = SYSTEM_ROOT[0].to_s
      pi = 0
      while pi < paths.size
        dir = paths[pi].to_s
        pi += 1
        # On POSIX the PATH has the directories of the host too, whose
        # programs are not Ruby
        next if posix && !dir.start_with?(root)
        file = "#{dir}/#{name}"
        return file if File.file? file
      end
    end
    nil
  end

  def initialize(clean: false)
    require 'editor' # To save memory
    clean and IO.wait_terminal(timeout: 2) and IO.clear_screen
    @editor = Editor::Line.new
    @jobs = []
  end

  LOGO = if RUBY_ENGINE == "mruby/c"
    [
      "0111111101111111011100001110111111110011111100111111001100001101111110011000011",
      "0110000001100000011110011110000110000110000110110001101100001101100011001100110",
      "0111111001111110011011110110000110000110000110111111001100001101111110000111100",
      "0110000001100000011001100110000110000110000110110001101100001101100011000011000",
      "0110000001111111011000000110000110000011111100110001100111111001111110000011000",
      "0000000000000000000000000000000000000000000000000000000000000000000000000000000"
    ]
  else
    [
      "01111110001100011111100011111100011111100011000011001111110011000011",
      "01100011001100110000000110000110011000110011000011001100011001100110",
      "01111110001100110000000110000110011111100011000011001111110000111100",
      "01100000001100110000000110000110011000110011000011001100011000011000",
      "01100000001100011111100011111100011000110001111110001111110000011000",
      "00000000000000000000000000000000000000000000000000000000000000000000"
    ]
  end
  LOGO_WIDTH = LOGO[0].bytesize
  author = "@hasumikin"
  space = " " * ((LOGO_WIDTH - author.bytesize) / 2)
  AUTHOR = space + author + space
  AUTHOR_COLOR = 207

  def show_logo(color_num = 6) # color_num: 0..11
    return if ENV['TERM'] == "dumb"
    return if @editor.width < LOGO_WIDTH
    margin = " " * ((@editor.width - LOGO_WIDTH) / 2)

    # ASCII byte codes used for comparisons and codepoint appends below.
    b0 = 48  # '0' background
    b1 = 49  # '1' lit
    b2 = 50  # '2' shadow
    bsp = 32 # ' '

    # Add shadow. Mutates LOGO in place and is idempotent across calls
    # (after the first run the target cells hold b2, failing the == b0 guard).
    # getbyte(x-1) is only evaluated when getbyte(x)==b1, and column 0 is never
    # lit, so the negative index is never reached.
    y = 0
    while y < LOGO.size
      below = LOGO[y + 1]
      break if below.nil?
      row = LOGO[y]
      break if row.nil?
      w = row.bytesize
      x = 0
      while x < w
        if row.getbyte(x) == b1 && below.getbyte(x - 1) == b0
          below.setbyte(x - 1, b2)
        end
        x += 1
      end
      y += 1
    end

    grad_start = 160 + (6 * color_num)
    grad_slice = LOGO_WIDTH / 5
    shadow_offset = 144
    n_slices = (LOGO_WIDTH + grad_slice - 1) / grad_slice

    # The only per-cell interpolations depend solely on the slice index, so
    # build them once here instead of once per cell.
    lit_esc = []   #: Array[String]
    shadow_bg = [] #: Array[String]
    si = 0
    while si < n_slices
      color = grad_start + si
      lit_esc << "\e[48;5;#{color}m\e[38;5;226m:\e[0m"
      shadow_bg << "\e[48;5;#{color - shadow_offset}m"
      si += 1
    end
    author_fg = "\e[38;5;#{AUTHOR_COLOR}m"
    shadow = "\e[38;5;235m:"
    reset = "\e[0m"

    # One reused buffer. On mruby, clear keeps capacity so rows 1.. render
    # without reallocating; the whole logo emits with a handful of temporaries
    # instead of ~1500, which also keeps the heap unfragmented.
    line = ""
    last = LOGO.size - 1
    y2 = 0
    while y2 < LOGO.size
      row = LOGO[y2]
      break if row.nil?
      w = row.bytesize
      is_last = (y2 == last)
      line.clear
      line << margin
      # steep cannot keep `x` typed as Integer through this loop body (same
      # limitation the original suppressed on `x += 1`), so ignore the spurious
      # nil-union errors on the lines that use it.
      x = 0
      while x < w # steep:ignore
        c = row.getbyte(x) # steep:ignore
        si = x / grad_slice # steep:ignore
        if c == b0
          if is_last
            line << author_fg
            ab = AUTHOR.getbyte(x) # steep:ignore
            line << ab if ab
          else
            line << bsp
          end
        elsif c == b1
          esc = lit_esc[si] and line << esc
        elsif c == b2
          bg = shadow_bg[si] and line << bg
          if is_last
            ab = AUTHOR.getbyte(x) # steep:ignore
            if ab == bsp
              line << shadow
            else
              line << author_fg
              line << ab if ab
            end
          else
            line << shadow
          end
          line << reset
        end
        x += 1 # steep:ignore
      end
      line << 10 # trailing newline (replaces the per-row puts)
      print line
      sleep_ms 3 # For GC.scheduler_driven step
      y2 += 1
    end
    puts reset
  end

  def start(mode = :shell)
    case mode
    when :irb
      @editor.prompt = "irb"
      run_irb
      puts
    when :shell
      run_shell
      print "bye\e[0m"
      exit
      return
    else
      raise ArgumentError, "Unknown mode: #{mode}"
    end
  end

  def exit(code = 0)
    raise # to restart
  end

  def run_shell
    # While the shell waits for input, a job that got Ctrl-Z while its
    # task was suspended by itself is suspended as soon as its event
    # resumes it (Sandbox#poll_pending_suspend).
    idle_handler = Proc.new { poll_jobs } #: ^() -> void
    @editor.idle_handler = idle_handler
    @editor.start do |editor, buffer, c|
      case c
      when 2 # Ctrl-B (STX) - enter machine communication mode
        buffer.clear
        puts "\n^B"
        $stdout.write("\x06") # ACK - signal browser to start binary capture
        PicoModem.session($stdin, $stdout)
        editor.raw_takeover
      when 3 # Ctrl-C
        buffer.clear
        puts "\n^C\e[0J"
      when 4 # Ctrl-D EOF
        if buffer.empty?
          puts "\n^D" # Cannot logout
        else
          c = 10
          redo # treat as Enter key to execute the command in buffer
        end
      when 10, 13
        puts
        command_line = buffer.dump.chomp.strip
        editor.save_history
        buffer.clear
        cleanup_jobs

        # Parse command line using new parser
        unless command_line.empty?
          begin
            parser = Parser.new(command_line)
            ast = parser.parse

            execute_ast(ast) if ast
          rescue => e
            puts e.message
          end
        end
      when 26 # Ctrl-Z
        puts "\n^Z\e[0J"
        Machine.exit(0)
      end
    end
  end

  def run_irb
    # Workaround for new mruby-task in mruby/mruby
    sandbox = Sandbox.new('irb')
    sandbox.compile("_ = nil")
    sandbox.execute
    sandbox.wait(timeout: nil)
    sandbox.suspend
    @editor.start do |editor, buffer, c|
      case c
      when 3 # Ctrl-C
        buffer.clear
        puts "\n^C\e[0J"
      when 4  # Ctrl-D EOF = logout
        break if buffer.empty?
      when 26 # Ctrl-Z
        Signal.trap(:CONT) do
          Machine.signal_self_manage
        end
        puts "\n^Z\e[0J"
        Signal.raise(:TSTP)
      when 10, 13 # LF(\n)=10, CR(\r)=13
        case script = buffer.dump.chomp
        when ""
          puts
        when "quit", "exit"
          break
        else
          # The rescue clause itself gives the exception as the value of the
          # begin expression. A trailing `; _` after `end` compiles to
          # `RETURN R1` without a MOVE, and on mruby/c Sandbox#result then
          # reads a register that does not hold the exception.
          if buffer.lines[-1][-1] == "\\" || !sandbox.compile("begin; _ = (#{script}); rescue Exception => _; _; end", filename: "(irb)")
            buffer.put :ENTER
          else
            editor.feed_at_bottom
            editor.save_history
            executed = false
            STDIN.cooked do
              executed = sandbox.execute
              sandbox.wait(timeout: nil)
              sandbox.suspend
            end
            if executed
              result = sandbox.result
              if result.is_a?(Exception)
                puts "#{result.message} (#{result.class})"
              else
                puts "=> #{result.inspect}"
              end
            end
            buffer.clear
            editor.history_head
          end
        end
      else
        editor.debug c
      end
    end
  ensure
    # close, not terminate: terminate leaves the task in the scheduler
    # and registered as a GC root, so every irb session leaks one task.
    sandbox.close
  end

  def builtin?(name)
    # The builtin commands are private methods. Since mruby 499577695,
    # respond_to? hides private methods unless include_all is true.
    self.respond_to?(name, true)
  end

  def execute_ast(ast)
    case ast.type
    when :command
      execute_command_node(ast)
    when :pipeline
      execute_pipeline_node(ast)
    else
      raise "Unknown AST node type: #{ast.type}"
    end
  end

  def execute_command_node(node)
    data = node.data
    name = data[:name]
    args = data[:args]
    redirects = data[:redirects]

    # Handle redirections
    redirect_in = nil
    redirect_out = nil
    redirect_mode = nil

    ri = 0
    while ri < redirects.size
      redir = redirects[ri]
      case redir.data[:type]
      when :input
        redirect_in = redir.data[:target]
      when :output
        redirect_out = redir.data[:target]
        redirect_mode = :write
      when :append
        redirect_out = redir.data[:target]
        redirect_mode = :append
      end
      ri += 1
    end

    # Check if builtin command
    if builtin?("_#{name}")
      if redirect_in || redirect_out
        # Execute builtin with file redirection
        execute_builtin_with_redirect(name, args, redirect_in, redirect_out, redirect_mode)
      else
        # Normal builtin execution
        send("_#{name}", *args)
      end
    else
      # Execute external command
      cmd_args = [name] + args

      if redirect_in || redirect_out
        # Execute with file redirection
        execute_with_file_redirect(cmd_args, redirect_in, redirect_out, redirect_mode)
      else
        # Normal execution
        job = Job.new(*cmd_args)
        @jobs << job
        job.exec
      end
    end
  end

  def execute_pipeline_node(node)
    commands = node.data[:commands]

    # Extract redirects from the last command
    last_cmd = commands.last
    redirects = last_cmd.data[:redirects]

    redirect_in = nil
    redirect_out = nil
    redirect_mode = nil

    ri = 0
    while ri < redirects.size
      redir = redirects[ri]
      case redir.data[:type]
      when :input
        redirect_in = redir.data[:target]
      when :output
        redirect_out = redir.data[:target]
        redirect_mode = :write
      when :append
        redirect_out = redir.data[:target]
        redirect_mode = :append
      end
      ri += 1
    end

    cmd_arrays = [] #: Array[Array[String]]
    ci = 0
    while ci < commands.size
      cmd_node = commands[ci]
      cmd_arrays << ([cmd_node.data[:name]] + cmd_node.data[:args])
      ci += 1
    end

    if redirect_in || redirect_out
      # Execute pipeline with file redirection
      old_stdin = $stdin
      old_stdout = $stdout

      begin
        if redirect_in
          input_file = redirect_in
          # @type var input_file: String
          if File.exist?(input_file)
            $stdin = File.open(input_file, 'r')
          else
            puts "#{input_file}: No such file or directory"
            return
          end
        end

        if redirect_out
          output_file = redirect_out
          mode = redirect_mode == :append ? 'a' : 'w'
          # @type var output_file: String
          $stdout = File.open(output_file, mode)
        end

        pipeline = Pipeline.new(cmd_arrays)
        pipeline.exec
      ensure
        $stdin.close if redirect_in && $stdin != old_stdin
        $stdout.close if redirect_out && $stdout != old_stdout
        $stdin = old_stdin
        $stdout = old_stdout
      end
    else
      pipeline = Pipeline.new(cmd_arrays)
      pipeline.exec
    end
  end

  def execute_with_file_redirect(cmd_args, redirect_in, redirect_out, redirect_mode)
    old_stdin = $stdin
    old_stdout = $stdout

    begin
      # Setup input redirection
      if redirect_in
        if File.exist?(redirect_in)
          $stdin = File.open(redirect_in, 'r')
        else
          puts "#{redirect_in}: No such file or directory"
          return
        end
      end

      # Setup output redirection
      if redirect_out
        mode = redirect_mode == :append ? 'a' : 'w'
        $stdout = File.open(redirect_out, mode)
      end

      # Execute command
      job = Job.new(*cmd_args)
      begin
        job.exec
      ensure
        job.close
      end
    ensure
      # Close and restore
      $stdin.close if redirect_in && $stdin != old_stdin
      $stdout.close if redirect_out && $stdout != old_stdout
      $stdin = old_stdin
      $stdout = old_stdout
    end
  end

  def execute_builtin_with_redirect(name, args, redirect_in, redirect_out, redirect_mode)
    old_stdin = $stdin
    old_stdout = $stdout

    begin
      # Setup input redirection
      if redirect_in
        if File.exist?(redirect_in)
          $stdin = File.open(redirect_in, 'r')
        else
          puts "#{redirect_in}: No such file or directory"
          return
        end
      end

      # Setup output redirection
      if redirect_out
        mode = redirect_mode == :append ? 'a' : 'w'
        $stdout = File.open(redirect_out, mode)
      end

      # Execute builtin command
      send("_#{name}", *args)
    ensure
      # Close and restore
      $stdin.close if redirect_in && $stdin != old_stdin
      $stdout.close if redirect_out && $stdout != old_stdout
      $stdin = old_stdin
      $stdout = old_stdout
    end
  end

  private

  if RUBY_ENGINE == "mruby/c"
    def send(name, *args)
      case name
      when "_type"
        _type(*args)
      when "_echo"
        _echo(*args)
      when "_reboot"
        _reboot(*args)
      when "_bootsel"
        _bootsel(*args)
      when "_pwd"
        _pwd(*args)
      when "_cd"
        _cd(*args)
      when "_exit", "_quit"
        _exit(*args)
      when "_jobs"
        _jobs(*args)
      when "_bg"
        _bg(*args)
      when "_fg"
        _fg(*args)
      when "_export"
        _export(*args)
      else
        raise NameError.new("undefined method `#{name}' for #{self.class}")
      end
    end
  end

  # Builtin command wishlist:
  #  alias
  #  cd
  #  echo
  #  export
  #  exec
  #  exit
  #  fc
  #  fg
  #  help
  #  history
  #  jobs
  #  kill
  #  pwd
  #  reboot
  #  type
  #  unset

  def _type(*args)
    i = 0
    while i < args.size
      name = args[i]
      puts if 0 < i
      if builtin?("_#{name}")
        print "#{name} is a shell builtin"
      elsif path = Shell.find_executable(name)
        print "#{name} is #{path}"
      else
        print "type: #{name}: not found"
      end
      i += 1
    end
    puts
  end

  def _echo(*args)
    i = 0
    while i < args.size
      print " " if 0 < i
      print args[i]
      i += 1
    end
    puts
  end

  # reboot [--bootloader]
  #   --bootloader: restart in the BOOTSEL mode (RP2040 and RP2350)
  def _reboot(*args)
    if args.empty?
      Machine.reboot 500
    elsif args.size == 1 && args[0] == "--bootloader"
      begin
        Machine.reboot 500, bootloader: true
      rescue NotImplementedError => e
        # Not a StandardError on mruby: the rescue of run_shell does not
        # catch it, and the shell ends
        puts e.message
      end
    else
      puts "usage: reboot [--bootloader]"
    end
  end

  # The same as reboot --bootloader
  def _bootsel(*args)
    _reboot("--bootloader")
  end

  def _pwd(*args)
    puts(ENV['PWD'] = Dir.pwd)
  end

  def _cd(*args)
    dir = case args[0]
    when nil
      ENV['HOME'] || ENV_DEFAULT_HOME
    when "-"
      ENV['OLDPWD'] || Dir.pwd
    else
      args[0]
    end
    if File.file?(dir)
      puts "cd: #{dir}: Not a directory"
      return false
    elsif !Dir.exist?(dir)
      puts "cd: #{dir}: No such file or directory"
      return false
    end
    ENV['OLDPWD'] = Dir.pwd
    Dir.chdir(dir)
    ENV['PWD'] = Dir.pwd
  end

  def _exit(*args)
    print "bye\n\e[0m"
    Machine.exit(0)
  end
  alias _quit _exit

  def _jobs(*args)
    i = 0
    while i < @jobs.size
      job = @jobs[i]
      mark = if i == @jobs.size - 1
               "+"
             else
               " "
             end
      puts "[#{i}]#{mark}  #{job.state.to_s.ljust(16, ' ')}#{job.name}"
      i += 1
    end
  end

  def _bg(*args)
    # TODO
    puts "bg: not implemented"
  end

  def _fg(*args)
    if @jobs.empty?
      puts "fg: no jobs"
      return
    end
    num = args[0]&.to_i
    if num.nil?
      num = @jobs.size - 1
    end
    if job = @jobs[num]
      job.resume
    else
      puts "fg: #{num}: no such job"
    end
  end

  # export KEY=VALUE
  #  => args[0] = "KEY=VALUE"
  # export KEY="VALUE"
  #  => args[0] = "KEY"
  #     args[1] = "VALUE"
  # export KEY="VALUE=A"
  #  => args[0] = "KEY="
  #     args[1] = "VALUE=A"
  def _export(*args)
    if args.empty?
      env_keys = ENV.keys
      ei = 0
      while ei < env_keys.size
        key = env_keys[ei]
        puts "#{key}=\"#{ENV[key]}\""
        ei += 1
      end
      return
    end
    while arg = args.shift
      key, value = arg.split("=", 2)
      if value.nil?
        if arg = args.shift
          value = arg
        else
          value = nil
        end
      end
      ENV[key] = value || ""
    end
  end

  # No output here: the editor owns the line. `jobs` shows the state.
  def poll_jobs
    i = 0
    while i < @jobs.size
      @jobs[i].poll_pending_suspend
      i += 1
    end
  end

  def cleanup_jobs
    i = @jobs.size - 1
    while 0 <= i
      if @jobs[i].state == :DORMANT
        @jobs[i].close
        @jobs.delete_at(i)
      end
      i -= 1
    end
  end

end
