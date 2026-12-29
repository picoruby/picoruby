MRuby::Gem::Specification.new('picoruby-rbconfig') do |spec|
  spec.license = 'MIT'
  spec.author  = 'Akira Matsuda'
  spec.summary = "RbConfig, as CRuby's rbconfig (mruby VM only)"
  spec.description = 'RbConfig.ruby, the path of the running interpreter, and RbConfig::CONFIG, the table CRuby libraries read: host_os, bindir, ruby_install_name, EXEEXT and the rest, from the build and the executable.'

  spec.require_name = 'rbconfig'
  spec.add_dependency 'picoruby-mruby'
end
