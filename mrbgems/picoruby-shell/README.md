# picoruby-shell

Interactive shell for PicoRuby - command-line interface and REPL.

## Overview

Provides an interactive shell/REPL for PicoRuby with command execution and Ruby evaluation.

## Features

- **REPL**: Interactive Ruby evaluation
- **File System**: Navigate and manage files
- **Command Execution**: Run shell-like commands
- **History**: Command history support
- **Tab Completion**: Auto-completion (if available)

## Usage

```ruby
require 'shell'

# Start shell
Shell.start
```

## Built-in Commands

Typically includes commands like:
- `ls` - List files
- `cd` - Change directory
- `pwd` - Print working directory
- `cat` - Display file contents
- `mkdir` - Create directory
- `rm` - Remove file
- `help` - Show help

## REPL Mode

Type Ruby code directly:
```ruby
> 1 + 2
=> 3

> name = "PicoRuby"
=> "PicoRuby"

> puts "Hello, #{name}!"
Hello, PicoRuby!
=> nil
```

## Choosing the executables in a build

By default a build puts every file in `shell_executables/` into the image,
and `Shell.setup_system_executables` writes each one to the board's disk.
A board with little flash or a small disk can list the executables to put in:

```ruby
MRuby::CrossBuild.new("nrf52") do |conf|
  conf.shell_executables = %w(
    cat cp date df dfucat free head hello install irb ls mkdir mv r2p2 rm
    setup_rtc setup_sdcard sl tail taskstat touch uptime
  )
  # ...
end
```

- The names are basenames without `.rb`. Strings and Symbols both work.
- A name with no file in `shell_executables/` stops the build.
- Without the setting (`nil`), the build puts in all the executables.
- Without `r2p2` in the list, the board does not get `/etc/init.d/r2p2`.
- A file that is already on the board's disk stays there after you take
  its name out of the list. `Shell.setup_system_executables` only writes
  files; it does not delete them.

## Notes

- Useful for interactive development
- Debugging embedded systems
- System administration
- Educational purposes
- Requires VFS for file operations
- Commands are implemented in `shell_executables/` directory
