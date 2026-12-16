require "json"
require "machine"
require "picorubyvm"
require "random"
require "time"

# Ruby 4.1 adds AbstractMethodError under ScriptError (Feature #18915). A
# method of a base class raises it when a subclass does not give the method.
# Define it for a VM that does not have it. mruby/c has no ScriptError: there
# it is under Exception. In both cases, "rescue => e" does not catch it.
unless Object.const_defined?(:AbstractMethodError)
  if Object.const_defined?(:ScriptError)
    class AbstractMethodError < ScriptError
    end
  else
    class AbstractMethodError < Exception
    end
  end
end

# The parts of a device that records data and sends messages over a network.
# The application selects a link (WiFi, BLE or cellular) and puts the parts
# together.
module IoT
  # The version of the API. A breaking change increases it by 1. An
  # application can stop if the version is not the one that it knows.
  VERSION = 1
end
