# Kernel#system of mruby-process-spawn, with the terminal handed to the
# command of the host while it runs: r2p2 keeps the terminal in raw mode
# and reads it on a thread of its own, so the command would get neither
# Ctrl-C nor what the user types.
module Kernel
  alias __system_without_terminal system
  private :__system_without_terminal

  def system(*args)
    Machine.__host_terminal(true)
    begin
      __system_without_terminal(*args)
    ensure
      Machine.__host_terminal(false)
    end
  end
  module_function :system
end
