# The Encoding of mruby (mruby-encoding) is a module, and its constants are
# the names as frozen strings. CRuby libraries call methods of an Encoding
# object on them, such as #name. This file replaces each constant with an
# Encoding::Name of the same text, a String that has those methods.
#
# mruby-encoding reads the constants by name each time (String#encoding,
# Encoding.find), so it returns the new values. Its C side takes a value as
# the String it is.

# The name of an encoding, as the constants of Encoding hold it
class Encoding::Name < String
  # A plain String, as Encoding#name of CRuby returns
  def name
    String.new(self)
  end
end

# The constants of mruby-encoding, an alias after the name it shares the
# value with
[[:UTF_8], [:ASCII_8BIT, :BINARY], [:US_ASCII, :ASCII]].each do |names|
  first = names[0]
  next unless Encoding.const_defined?(first)
  value = Encoding::Name.new(Encoding.const_get(first)).freeze
  names.each { |name| Encoding.const_set(name, value) }
end

# The name only: mruby has no EUC-JP strings. IRB names the constant for a
# legacy locale such as ja_JP.ujis (irb/locale.rb).
Encoding.const_set(:EUC_JP, Encoding::Name.new("EUC-JP").freeze) unless Encoding.const_defined?(:EUC_JP)
