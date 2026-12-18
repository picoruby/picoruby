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
end
