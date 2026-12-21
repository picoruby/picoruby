# The entry of the prism gem 2.1.0 (lib/prism.rb, with the class methods
# of lib/prism/ffi.rb) over Prism::LibRubyParser, the C part of this gem.
#
# The Ruby files of the prism gem (node.rb, serialize.rb and the others)
# are not built in. They come from the load path, as lib/prism.rb loads
# them. A program puts the lib directory of the prism gem on the load
# path (`picoruby -I <prism>/lib`).
#
# The files that lib/prism.rb requires are required here when they are
# first needed: on a constant of Prism that is missing, and before the
# first parse. The files that lib/prism.rb autoloads are autoloaded.
module Prism
  # The files lib/prism.rb requires, in its order
  RUBY_FILES = [
    "prism/polyfill/byteindex",
    "prism/polyfill/warn",
    "prism/node",
    "prism/node_ext",
    "prism/parse_result"
  ]

  # The constants lib/prism.rb autoloads
  autoload :BasicVisitor, "prism/visitor"
  autoload :Compiler, "prism/compiler"
  autoload :DesugarCompiler, "prism/desugar_compiler"
  autoload :Dispatcher, "prism/dispatcher"
  autoload :DotVisitor, "prism/dot_visitor"
  autoload :DSL, "prism/dsl"
  autoload :InspectVisitor, "prism/inspect_visitor"
  autoload :LexCompat, "prism/lex_compat"
  autoload :MutationCompiler, "prism/mutation_compiler"
  autoload :NodeFind, "prism/node_find"
  autoload :Pattern, "prism/pattern"
  autoload :Reflection, "prism/reflection"
  autoload :Relocation, "prism/relocation"
  autoload :Serialize, "prism/serialize"
  autoload :Translation, "prism/translation"
  autoload :Visitor, "prism/visitor"

  # The values of pm_errors_format_type_t
  ERRORS_FORMAT_TYPES = {
    PM_ERRORS_FORMAT_PLAIN: 1,
    PM_ERRORS_FORMAT_STYLE: 2,
    PM_ERRORS_FORMAT_COLOR: 3
  }

  # The set of options that are understood by the parsing APIs. raise_error
  # is not listed: raise_error_format_type deletes it from the options.
  DUMP_OPTIONS_KEYS = [:attach_comments, :command_line, :encoding, :filepath, :freeze, :frozen_string_literal, :line, :main_script, :partial_script, :scopes, :version]

  class CurrentVersionError < ArgumentError
    def initialize(version)
      message = +"invalid version: Requested to parse as `version: 'current'`; "
      major = nil
      minor = nil
      if version.match?(/\A\d+\.\d+.\d+\z/)
        major, minor = version.split(".").map(&:to_i)
      end

      if major && minor && ((major < 3) || (major == 3 && minor < 3))
        message << " #{version} is below the minimum supported syntax."
      else
        message << " #{version} is unknown. Please update the `prism` gem."
      end

      super(message)
    end
  end

  # Requires the files that lib/prism.rb requires, once. Answers whether
  # this call required them.
  def self.require_ruby_files
    return false if @ruby_files_required
    @ruby_files_required = true
    begin
      RUBY_FILES.each { |file| require file }
    rescue LoadError => e
      @ruby_files_required = false
      raise LoadError, "#{e.message} (Prism needs the lib directory of the prism gem #{VERSION} on the load path)"
    end
    true
  end
  private_class_method :require_ruby_files

  def self.const_missing(name)
    return const_get(name) if require_ruby_files && const_defined?(name, false)
    super
  end

  def self.lex_compat(source, **options)
    LexCompat.new(source, **options).result
  end

  def self.load(source, serialized, freeze = false)
    Serialize.load_parse(source, serialized, freeze)
  end

  def self.find(callable)
    NodeFind.find(callable)
  end

  class << self
    def dump(source, **options)
      dump_common(source, options)
    end

    def dump_file(filepath, **options)
      options[:filepath] = filepath
      dump_common(File.read(filepath), options)
    end

    def lex(code, **options)
      lex_common(code, options)
    end

    def lex_file(filepath, **options)
      options[:filepath] = filepath
      lex_common(File.read(filepath), options)
    end

    def parse(code, **options)
      parse_common(code, options)
    end

    def parse_file(filepath, **options)
      options[:filepath] = filepath
      parse_common(File.read(filepath), options)
    end

    def parse_comments(code, **options)
      parse_comments_common(code, options)
    end

    def parse_file_comments(filepath, **options)
      options[:filepath] = filepath
      parse_comments_common(File.read(filepath), options)
    end

    def parse_lex(code, **options)
      parse_lex_common(code, options)
    end

    def parse_lex_file(filepath, **options)
      options[:filepath] = filepath
      parse_lex_common(File.read(filepath), options)
    end

    def parse_success?(code, **options)
      parse_success_common(code, options)
    end

    def parse_failure?(code, **options)
      !parse_success?(code, **options)
    end

    def parse_file_success?(filepath, **options)
      options[:filepath] = filepath
      parse_success_common(File.read(filepath), options)
    end

    def parse_file_failure?(filepath, **options)
      !parse_file_success?(filepath, **options)
    end

    def profile(source, **options)
      dump_common(source, options)
      nil
    end

    def profile_file(filepath, **options)
      dump_file(filepath, **options)
      nil
    end

    private

    def dump_common(code, options)
      if (format_type = raise_error_format_type(options))
        raise_error(code, options, format_type)
      end

      dumped = LibRubyParser.parse(code, dump_options(options))
      dumped.freeze if options.fetch(:freeze, false)
      dumped
    end

    def lex_common(code, options)
      format_type = raise_error_format_type(options)
      serialized = LibRubyParser.lex(code, dump_options(options))
      result = Serialize.load_lex(code, serialized, options.fetch(:freeze, false))

      raise_error(code, options, format_type) if format_type && result.failure?
      result
    end

    def parse_common(code, options)
      format_type = raise_error_format_type(options)
      serialized = dump_common(code, options)
      result = Serialize.load_parse(code, serialized, options.fetch(:freeze, false))

      raise_error(code, options, format_type) if format_type && result.failure?
      result
    end

    def parse_comments_common(code, options)
      if (format_type = raise_error_format_type(options))
        raise_error(code, options, format_type)
      end

      serialized = LibRubyParser.parse_comments(code, dump_options(options))
      Serialize.load_parse_comments(code, serialized, options.fetch(:freeze, false))
    end

    def parse_lex_common(code, options)
      format_type = raise_error_format_type(options)
      serialized = LibRubyParser.parse_lex(code, dump_options(options))
      result = Serialize.load_parse_lex(code, serialized, options.fetch(:freeze, false))

      raise_error(code, options, format_type) if format_type && result.failure?
      result
    end

    def parse_success_common(code, options)
      format_type = raise_error_format_type(options)
      success = LibRubyParser.parse_success?(code, dump_options(options))

      raise_error(code, options, format_type) if format_type && !success
      success
    end

    # Takes the raise_error option out of the options and answers the
    # format of the errors to raise, or nil if raising is disabled.
    def raise_error_format_type(options)
      case (value = options.delete(:raise_error))
      when nil, false
        nil
      when true
        # As CRuby does: color when $stderr is a terminal (unless NO_COLOR
        # is set), bold when NO_COLOR is set, plain otherwise
        if $stderr.respond_to?(:tty?) && $stderr.tty?
          no_color = ENV["NO_COLOR"]
          (no_color.nil? || no_color.empty?) ? :PM_ERRORS_FORMAT_COLOR : :PM_ERRORS_FORMAT_STYLE
        else
          :PM_ERRORS_FORMAT_PLAIN
        end
      when :plain
        :PM_ERRORS_FORMAT_PLAIN
      when :style
        :PM_ERRORS_FORMAT_STYLE
      when :color
        :PM_ERRORS_FORMAT_COLOR
      when Symbol
        raise ArgumentError, "invalid raise_error value: #{value}"
      else
        raise TypeError, "wrong argument type #{value.class} (expected Symbol)"
      end
    end

    # Raises the error of the source in the given format. Answers nil if
    # the source has no error.
    def raise_error(code, options, format_type)
      level, formatted = LibRubyParser.parse_errors_format(code, dump_options(options), ERRORS_FORMAT_TYPES[format_type])
      return if level == -1

      encoding_name, _, message = formatted.partition("\0")

      case level
      when 0 # syntax
        error = SyntaxError.new(message.force_encoding(encoding_name))
        error.instance_variable_set(:@path, options.fetch(:filepath, ""))
        raise error
      when 1 # argument
        raise ArgumentError, message.force_encoding(encoding_name)
      when 2 # load
        error = LoadError.new(message)
        error.instance_variable_set(:@path, nil)
        raise error
      else
        raise "Unknown error level: #{level}"
      end
    end

    def dump_options_command_line(options)
      command_line = options.fetch(:command_line, "")
      raise ArgumentError, "command_line must be a string" unless command_line.is_a?(String)

      command_line.each_char.inject(0) do |value, char|
        case char
        when "a" then value | 0b000001
        when "e" then value | 0b000010
        when "l" then value | 0b000100
        when "n" then value | 0b001000
        when "p" then value | 0b010000
        when "x" then value | 0b100000
        else raise ArgumentError, "invalid command_line option: #{char}"
        end
      end
    end

    def dump_options_version(version)
      case version
      when "current"
        version_string_to_number(RUBY_VERSION) || raise(CurrentVersionError, RUBY_VERSION)
      when "latest"
        0 # Handled in pm_parser_init
      when "nearest", nil
        dump = version_string_to_number(RUBY_VERSION)
        return dump if dump
        if RUBY_VERSION < "3.3"
          version_string_to_number("3.3")
        else
          0 # Handled in pm_parser_init
        end
      else
        version_string_to_number(version) || raise(ArgumentError, "invalid version: #{version}")
      end
    end

    # Converts a version string like "4.0.0" or "4.0" into a number.
    # Answers nil if the version is unknown.
    def version_string_to_number(version)
      case version
      when /\A3\.3(\.\d+)?\z/
        1
      when /\A3\.4(\.\d+)?\z/
        2
      when /\A3\.5(\.\d+)?\z/, /\A4\.0(\.\d+)?\z/
        3
      when /\A4\.1(\.\d+)?\z/
        4
      end
    end

    # Packs the options into the bytes that pm_options_read() reads. Every
    # parse comes here first, so the Ruby files are required here.
    def dump_options(options)
      require_ruby_files
      unknown_keys = options.keys - DUMP_OPTIONS_KEYS
      raise ArgumentError, "unknown keyword: #{unknown_keys.first}" unless unknown_keys.empty?

      template = +""
      values = [] #: Array[untyped]

      template << "L"
      if (filepath = options[:filepath])
        values.push(filepath.bytesize, filepath.b)
        template << "A*"
      else
        values << 0
      end

      template << "l"
      values << options.fetch(:line, 1)

      template << "L"
      if (encoding = options[:encoding])
        name = encoding.is_a?(Encoding) ? encoding.name : encoding
        values.push(name.bytesize, name.b)
        template << "A*"
      else
        values << 0
      end

      template << "C"
      values << (options.fetch(:frozen_string_literal, false) ? 1 : 0)

      template << "C"
      values << dump_options_command_line(options)

      template << "C"
      values << dump_options_version(options[:version])

      template << "C"
      values << (options[:encoding] == false ? 1 : 0)

      template << "C"
      values << (options.fetch(:main_script, false) ? 1 : 0)

      template << "C"
      values << (options.fetch(:partial_script, false) ? 1 : 0)

      template << "C"
      values << (options.fetch(:freeze, false) ? 1 : 0)

      template << "C"
      values << (options.fetch(:attach_comments, false) ? 1 : 0)

      template << "L"
      if (scopes = options[:scopes])
        values << scopes.length

        scopes.each do |scope|
          locals = nil
          forwarding = 0

          case scope
          when Array
            locals = scope
          when Scope
            locals = scope.locals

            scope.forwarding.each do |forward|
              case forward
              when :*     then forwarding |= 0x1
              when :**    then forwarding |= 0x2
              when :&     then forwarding |= 0x4
              when :"..." then forwarding |= 0x8
              else raise ArgumentError, "invalid forwarding value: #{forward}"
              end
            end
          else
            raise TypeError, "wrong argument type #{scope.class.inspect} (expected Array or Prism::Scope)"
          end

          template << "L"
          values << locals.length

          template << "C"
          values << forwarding

          locals.each do |local|
            local_name = local.name
            template << "L"
            values << local_name.bytesize

            template << "A*"
            values << local_name.b
          end
        end
      else
        values << 0
      end

      values.pack(template)
    end
  end
end
