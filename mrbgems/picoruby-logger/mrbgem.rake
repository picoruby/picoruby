MRuby::Gem::Specification.new('picoruby-logger') do |spec|
  spec.license = 'MIT'
  spec.author  = 'HASUMI Hitoshi'
  spec.summary = 'Logger class'

  spec.add_dependency 'picoruby-time'
  spec.add_dependency 'picoruby-machine' # Machine.uptime_formatted
end
