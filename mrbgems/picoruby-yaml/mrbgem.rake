MRuby::Gem::Specification.new('picoruby-yaml') do |spec|
  spec.license = 'MIT'
  spec.author  = 'HASUMI Hitoshi'
  spec.summary = 'YAML parser for PicoRuby'

  if build.femtoruby?
    # object_id on mruby/c
    spec.add_dependency 'picoruby-metaprog'
    # for the !binary tag
    spec.add_dependency 'picoruby-base64'
  else
    # Array#pack('U') for the \u escapes, String#unpack('m') for !binary
    spec.add_dependency 'mruby-pack', gemdir: "#{MRUBY_ROOT}/mrbgems/picoruby-mruby/lib/mruby/mrbgems/mruby-pack"
  end

  if build.posix?
    if build.femtoruby?
      spec.add_dependency 'picoruby-posix-io'
    else
      spec.add_dependency 'mruby-io'
    end
  else
    spec.add_dependency 'picoruby-littlefs'
    spec.add_dependency 'picoruby-vfs'
  end
end

