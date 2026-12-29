MRuby::Gem::Specification.new('picoruby-etc') do |spec|
  spec.license = 'MIT'
  spec.author  = 'Akira Matsuda'
  spec.summary = "Etc, as CRuby's etc (mruby VM only)"
  spec.description = 'Etc.nprocessors, Etc.getlogin, Etc.uname, and the passwd and group databases: Etc.getpwuid, getpwnam, getgrgid and getgrnam answering Etc::Passwd and Etc::Group structs, with CRuby\'s errors for an unknown account.'
  spec.require_name = 'etc'
  spec.add_dependency 'picoruby-mruby'
  spec.add_dependency 'mruby-struct', gemdir: "#{MRUBY_ROOT}/mrbgems/picoruby-mruby/lib/mruby/mrbgems/mruby-struct"
end
