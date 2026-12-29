# picoruby-require

Dynamic library loading for PicoRuby (require/load functionality).

## Usage

```ruby
# Require a library (loads only once)
require 'json'
require 'json'  # Won't load again

# Load a file (loads every time)
load '/path/to/script.rb'

# Check what has been loaded
puts $LOADED_FEATURES.inspect

# Require relative (for CRuby compatibility)
require_relative './helper'
```

## API

### Methods

- `require(name)` - Load library by name (only once), returns true if loaded
- `load(path)` - Load file by path (every time), returns true
- `require_relative(path)` - Require file relative to current file (mruby VM only)
- `__dir__` - Directory of current file, or nil in an eval given no file (mruby VM only)

### Global Variables

- `$LOADED_FEATURES` - Array of already loaded library names/paths

## How It Works

### require(name)

1. Returns `false` if the name is in `$LOADED_FEATURES`
2. Asks the built-in gems (`extern`): one initialized at boot is added to `$LOADED_FEATURES` and `false` is returned; one the build initializes on require (mruby's `spec.lazy_init`) is initialized here, added under each name it is required by, and `true` is returned
3. Searches for the file in the load paths: `{name}.mrb`, then `{name}.rb`, in each directory of `$LOAD_PATH` (a name ending in `.rb` or `.mrb` is looked for as given, so `require "foo.rb"` looks for `foo.rb` only; an absolute name is taken as it is, `./` and `../` are relative to the working directory)
4. Loads the file if found and adds its real path to `$LOADED_FEATURES`
5. Returns `true` if loaded, `false` if already loaded
6. Raises `LoadError` if nothing is found

With `PICORB_REQUIRE_LOAD_PATH_FIRST` defined (the host build, `build_config/default.rb`), a built-in gem that is not initialized yet is initialized only when the load path has no file of that name: a program's own copy of a library (the logger of a `Gemfile.lock`) is the one loaded. A built-in initialized at boot is taken as before, whatever the load path has. The build config marks the gems to initialize on require with `lazy_init`. mruby initializes the named gem alone, so such a gem takes a dependency that is marked too through its own `require`, as a CRuby library does (picoruby-net-http requires `uri`), and the dependency gets the same choice between the load path and the built-in; a gem initialized at boot cannot depend on one marked (mruby refuses the build). A marked gem whose initialization raised (through a file it required, say) counts as initialized for mruby and is not initialized again in that process: the require that asked raises what the gem raised, and a later require of the gem raises `LoadError` unless the load path has a file of that name by then, which is loaded as above. mruby VM only.

### load(path)

1. Loads file at exact path specified
2. Always loads, even if previously loaded
3. Does not add to `$LOADED_FEATURES`
4. Raises `LoadError` if file not found

## Notes

- `.mrb` files are pre-compiled mruby bytecode
- In a `.mrb` file compiled without `-g`, `__dir__` returns nil and `require_relative` raises `LoadError`. Compile with `mrbc -g` to keep the file name.
- `.rb` files are Ruby source code
- `require` is preferred for libraries (loads once)
- `load` is useful for scripts that should run multiple times
