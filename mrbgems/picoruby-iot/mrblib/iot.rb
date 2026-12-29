require "json"
require "machine"
require "picorubyvm"
require "random"
require "time"

# The parts of a device that records data and sends messages over a network.
# The application selects a link (WiFi, BLE or cellular) and puts the parts
# together.
module IoT
  # The version of the API. A breaking change increases it by 1. An
  # application can stop if the version is not the one that it knows.
  VERSION = 1
end
