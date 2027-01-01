# mruby/c runs this file in a task of its own, and the load in
# Shell.bootstrap that waits for it takes Ctrl-C too: it would stop the boot
# instead of the program this file loads. Not on mruby, where load runs the
# file inline and nothing would clear this.
if RUBY_ENGINE == "mruby/c"
  Machine.signal_self_manage
  # Sandbox#wait reads the flag 5 ms after it starts this file. Let it, before
  # a load below starts another wait and a script that sets the flag again.
  sleep_ms 10
end

if Machine.wifi_available?
  if Shell.get_device(:gpio, 'TRIGGER_NMBLE')&.low?
    load "/bin/nmble"
  end
  wifi_config_path = ENV['WIFI_CONFIG_PATH'] || ENV_DEFAULT_WIFI_CONFIG_PATH
  if File.file?(wifi_config_path)
    ARGV[0] = "--check-auto-connect"
    load "/bin/wifi_connect"
    ARGV.clear
  end
end

begin
  if File.exist?("#{ENV['HOME']}/app.mrb")
    puts "Loading app.mrb"
    load "#{ENV['HOME']}/app.mrb"
  elsif File.exist?("#{ENV['HOME']}/app.rb")
    puts "Loading app.rb"
    load "#{ENV['HOME']}/app.rb"
  else
    require 'dfu'
    app = DFU::BootManager.resolve
    if app
      puts "Loading #{app}"
      load app
    else
      puts "No app found"
    end
  end
rescue StandardError, NoMemoryError, Interrupt => e
  puts "Error loading app: #{e}"
ensure
  # As in wifi_connect: do not leave a Ctrl-C to the shell's first command
  Machine.poll_signal
end
