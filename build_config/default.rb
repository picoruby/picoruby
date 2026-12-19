# The host build: `rake`, `rake host:prod` and `rake host:debug` build it
# into build/host. It runs CRuby libraries and programs as far as PicoRuby
# can, and `rake test:gems:host` tests its gems. picoruby.rb is the build
# that keeps to what a microcontroller has.
MRuby::Build.new do |conf|
  conf.toolchain :gcc

  conf.cc.defines << "MRB_TICK_UNIT=4"
  conf.cc.defines << "MRB_TIMESLICE_TICK_COUNT=3"

  conf.cc.defines << "PICORB_PLATFORM_POSIX"

  conf.cc.defines << "MRB_INT64"
  conf.cc.defines << "MRB_NO_BOXING"
  conf.cc.defines << "MRB_UTF8_STRING"
  # no cap of 4096 dynamic symbols, and so no symbol GC: a large library
  # interns more, and the host has the memory
  conf.cc.defines << "MRB_SYMBOL_MAX=0"
  # no cap of 131072 elements on an Array: a generated parser's state table
  # is a literal of 200,000, and the host has the memory
  conf.cc.defines << "MRB_ARY_LENGTH_MAX=0"
  # the uri gem's RFC 3986 patterns have 21 named groups; the default is 16
  conf.cc.defines << "REGEX_MAX_GROUPS=64"
  # Module#refine and using: IRB refines Binding for its completion
  conf.cc.defines << "MRB_USE_REFINEMENTS"

  # the libc allocator instead of estalloc: estalloc's heap is a fixed block
  # of 6,400 KB unless PICORUBY_HEAP_SIZE says otherwise, and a large library
  # (a Rails application) needs more; libc's grows as it is used, and the
  # host has the memory. PicoRubyVM.memory_statistics then answers only
  # {allocator: :LIBC}
  conf.picoruby(alloc_estalloc: false)

  # Link OpenSSL libraries for socket SSL support
  conf.linker.libraries << 'ssl'
  conf.linker.libraries << 'crypto'

  conf.gembox "mruby-posix"
  conf.gembox "minimum"
  conf.gembox "core"
  conf.gembox "stdlib"
  conf.gembox "shell"
  conf.gembox "networking"
  conf.gem core: "picoruby-shinonome"
  conf.gem core: "picoruby-bin-r2p2"

  # The CRuby-named gems a program may bring its own copy of (the logger,
  # drb, uri and net-http of a Gemfile.lock) are initialized on require
  # (mruby's spec.lazy_init) instead of at boot, and require looks on the
  # load path before it asks for them (PICORB_REQUIRE_LOAD_PATH_FIRST, see
  # picoruby-require), so the program's copy wins. net-http depends on uri
  # and requires it, as a CRuby library does, so the same choice is made
  # for the dependency; mruby initializes the named gem alone. picoruby-time,
  # -json, -yaml and -base64 stay as they are: gems initialized at boot
  # depend on them. uri is named here: a gem that comes in as a dependency
  # only is not in conf.gems yet.
  conf.gem core: "picoruby-uri"
  %w[picoruby-logger picoruby-drb picoruby-uri picoruby-net-http].each do |g|
    conf.gems[g].lazy_init = true
  end
  conf.cc.defines << "PICORB_REQUIRE_LOAD_PATH_FIRST"

  # The host build of R2P2 (picoruby.rb) plus standard mruby gems that the
  # device gemboxes leave out, for CRuby libraries run on the host. Code
  # that works here can fail on a device, which does not have these gems.
  mruby_gems = "#{MRUBY_ROOT}/mrbgems/picoruby-mruby/lib/mruby/mrbgems"
  %w[
    mruby-class-ext
    mruby-compar-ext
    mruby-range-ext
    mruby-symbol-ext
    mruby-struct
    mruby-set
    mruby-catch
    mruby-rational
    mruby-bigint
    mruby-complex
    mruby-coerce
    mruby-encoding-transcode
    mruby-errno
    mruby-exception-ext
    mruby-exit
    mruby-warning
    mruby-random
    mruby-random-formatter
    mruby-random-urandom
    mruby-signal
    mruby-process
    mruby-proc-binding
    mruby-io-ftype
    mruby-io-copy-stream
    mruby-stringio
    mruby-objectspace-weakmap
    mruby-objectspace-finalizer
    mruby-task-thread
    mruby-task-monitor
  ].each { |g| conf.gem gemdir: "#{mruby_gems}/#{g}" }
  # File.stat, File.lstat, IO#stat and File::Stat, mruby's own (FileUtils
  # needs them). It declares mruby-time for Time.at, which picoruby-time's
  # Time answers; PicoRuby has no mruby-time, so that dependency is dropped.
  conf.gem gemdir: "#{mruby_gems}/mruby-io-stat" do |spec|
    spec.dependencies.delete_if { |d| d[:gem] == "mruby-time" }
  end
  # Databases in the files of the host, with the unix VFS of SQLite. There is
  # no picoruby-vfs: it would take over File and Dir.
  conf.gem core: "picoruby-sqlite3"
  # CRuby's Digest (MD5, SHA1, SHA2) over picoruby-mbedtls
  conf.gem core: "picoruby-digest"
  # CRuby's StringScanner over picoruby-regexp
  conf.gem core: "picoruby-strscan"
  # \X (grapheme clusters) for picoruby-regexp: the Unicode tables a
  # microcontroller build leaves out. Not lazy: \X needs it before any
  # require.
  conf.gem core: "picoruby-regexp-ext"
  # String#grapheme_clusters over the tables of picoruby-regexp-ext
  conf.gem core: "picoruby-string-grapheme"
  # The Prism Ruby API (Prism.parse, Prism.lex) over the Prism that
  # mruby-compiler compiles, with its serialization API kept in
  conf.cc.defines << "MRC_PRISM_SERIALIZATION"
  conf.gem core: "picoruby-prism"
  # Module#ruby2_keywords and Proc#ruby2_keywords that mark nothing, so
  # that CRuby libraries such as delegate load
  conf.gem core: "picoruby-ruby2_keywords"
  # The encoding: and capacity: keywords of String.new, until mruby has them
  conf.gem core: "picoruby-string-new"
  # Array#pop with a count, until mruby has it
  conf.gem core: "picoruby-array-pop"
  # Encoding#name on the constants of Encoding, and Encoding::EUC_JP as a
  # name only, which CRuby libraries such as IRB use
  conf.gem core: "picoruby-encoding-ext"
  # CRuby's Date (mruby VM only: Rational)
  conf.gem core: "picoruby-date"
  # CRuby's BigDecimal (mruby VM only: Integer of any size, Rational)
  conf.gem core: "picoruby-bigdecimal"
  # CRuby's openssl, the parts over Mbed TLS (mruby VM only: Digest)
  conf.gem core: "picoruby-openssl"
  # CRuby's zlib over the gem's own deflate (mruby VM only)
  conf.gem core: "picoruby-zlib"
  # CRuby's Pathname
  conf.gem core: "picoruby-pathname"
  # CRuby's RbConfig: the running interpreter's path and the CONFIG table
  conf.gem core: "picoruby-rbconfig"
  # CRuby's Etc: processor count, login name, uname, passwd and group lookups
  conf.gem core: "picoruby-etc"
  # RubyGems as libraries touch it (Gem::Version and the rest), and a
  # Gemfile.lock's gems on the load path from GEM_PATH
  conf.gem core: "picoruby-rubygems"
  # picoirb: IRB of CRuby, with the gems that `rake picoirb:gems` installs
  conf.gem core: "picoruby-bin-picoirb"
end
