MRuby::Gem::Specification.new('picoruby-iot') do |spec|
  spec.license = 'MIT'
  spec.author  = 'HASUMI Hitoshi'
  spec.summary = 'Parts of a device that records data and sends messages over a network'

  # AbstractMethodError and the tasks of Runner need the mruby VM
  spec.add_conflict 'picoruby-mrubyc'

  # Only the gems that every link uses. The gems of a link (WiFi, BLE or
  # cellular) are not here: the user adds them to the build config, so that
  # the firmware does not carry the links that it does not use.
  spec.add_dependency 'picoruby-json'
  spec.add_dependency 'picoruby-machine'
  spec.add_dependency 'picoruby-picorubyvm'
  spec.add_dependency 'picoruby-random'
  spec.add_dependency 'picoruby-time'

  # The tests of the cellular link use the driver with a fake UART
  spec.add_dependency 'picoruby-quectel_cellular' if ENV['TEST_TASK']
end
