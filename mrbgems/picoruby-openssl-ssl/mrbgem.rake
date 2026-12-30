MRuby::Gem::Specification.new('picoruby-openssl-ssl') do |spec|
  spec.license = 'MIT'
  spec.author  = 'Akira Matsuda'
  spec.summary = "CRuby's OpenSSL::SSL, for clients (mruby VM on POSIX only)"
  spec.description = 'OpenSSL::SSL::SSLContext and SSLSocket with the API of CRuby, over the OpenSSL library of the host. An SSLSocket encrypts the connection it is given.'

  unless build.posix?
    raise "picoruby-openssl-ssl needs the OpenSSL library of a POSIX host (#{build.name})"
  end

  spec.add_dependency 'picoruby-mruby'
  spec.add_dependency 'picoruby-openssl'
  # the sockets, and IO#wait_readable that holds one task only
  spec.add_dependency 'picoruby-socket'

  spec.require_name = 'openssl/ssl'

  %w[ssl crypto].each do |lib|
    build.linker.libraries << lib unless build.linker.libraries.include?(lib)
  end
end
