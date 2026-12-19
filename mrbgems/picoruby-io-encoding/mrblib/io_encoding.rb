# mruby-io reads UTF-8 and binary only, and knows which one a stream
# reads (IO#binmode?). These methods report it the way StringIO of
# mruby does. CRuby returns nil from external_encoding of a write-only
# stream with no encoding named; these return UTF-8 there.

class IO
  # Encoding::BINARY for a binary stream, Encoding::UTF_8 otherwise; nil
  # where there is no Encoding (mruby-encoding)
  def external_encoding
    return nil unless Object.const_defined?(:Encoding)
    binmode? ? Encoding::BINARY : Encoding::UTF_8
  end

  # mruby converts no encoding on read. The RBS of CRuby says Encoding,
  # but CRuby returns nil here too.
  def internal_encoding # steep:ignore MethodBodyTypeMismatch
    nil
  end

  # Sets the encoding the stream reads, as far as mruby-io can: binary
  # mode for ASCII-8BIT, and nothing to change for UTF-8 or US-ASCII. nil
  # names Encoding.default_external. mruby-io cannot leave binary mode, so
  # a binary stream raises IOError for any other encoding. A name mruby
  # does not read is ignored with a warning, as CRuby ignores a name it
  # does not know. mruby converts nothing on read, so int is ignored. The
  # RBS of CRuby declares no options, but CRuby takes them (invalid: and
  # the like).
  def set_encoding(ext, int = nil, **_opts) # steep:ignore MethodParameterMismatch
    if int.nil? && ext.is_a?(String) && ext.include?(":")
      ext = ext.split(":", 2)[0]
    end
    ext = Encoding.default_external if ext.nil?
    enc = __find_encoding(ext)
    return self unless enc
    if enc == Encoding::BINARY
      binmode
    elsif binmode?
      raise IOError, "binary mode cannot be undone on this stream"
    end
    self
  end

  private

  # The Encoding constant of name, or nil after a warning when mruby does
  # not read it
  def __find_encoding(name)
    Encoding.find(name.to_s)
  rescue ArgumentError
    warn "warning: Unsupported encoding #{name} ignored"
    nil
  end
end
