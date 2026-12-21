# Kernel#system of mruby-process-spawn, with the terminal handed to the
# command of the host while it runs: r2p2 keeps the terminal in raw mode
# and reads it on a thread of its own, so the command would get neither
# Ctrl-C nor what the user types.
# The command gets the HOME that r2p2 started with (R2P2_HOST_HOME), not
# the one of r2p2, unless the caller gives a HOME.
module Kernel
  alias __system_without_terminal system
  private :__system_without_terminal

  def system(*args)
    home = ENV['R2P2_HOST_HOME']
    if home
      env = args[0].is_a?(Hash) ? args.shift : {}
      args.unshift({"HOME" => home}.merge(env))
    end
    Machine.__host_terminal(true)
    begin
      __system_without_terminal(*args)
    ensure
      Machine.__host_terminal(false)
    end
  end
  module_function :system
end
