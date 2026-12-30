MRuby::Gem::Specification.new('picoruby-openthread') do |spec|
  spec.license = 'MIT'
  spec.author  = 'ryosk7'
  spec.summary = 'OpenThread (IEEE 802.15.4 / Thread) networking for PicoRuby'

  spec.add_dependency 'picoruby-machine'

  spec.cc.include_paths << "#{dir}/include"

  # No OpenThread include path: the product Makefile compiles
  # ports/nrf52/openthread.c, the only file that needs one.
end
