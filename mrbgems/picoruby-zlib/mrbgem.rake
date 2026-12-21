MRuby::Gem::Specification.new('picoruby-zlib') do |spec|
  spec.license = 'MIT'
  spec.author  = 'Akira Matsuda'
  spec.summary = "CRuby's zlib over its own deflate (mruby VM only)"
  spec.description = 'Zlib.deflate/inflate, gzip/gunzip, crc32/adler32, the Deflate and Inflate streams and GzipWriter/GzipReader with the API of CRuby, over a DEFLATE implementation of its own (no libz).'

  spec.add_dependency 'picoruby-mruby'

  spec.require_name = 'zlib'
end
