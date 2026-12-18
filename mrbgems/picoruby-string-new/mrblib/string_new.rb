# String#initialize of mruby takes one optional argument and no
# keywords. CRuby also takes encoding: and capacity:, and libraries
# such as Reline call String.new with them. This wraps the method of
# mruby and adds the two keywords.

class String
  alias __initialize_without_keywords initialize
  private :__initialize_without_keywords

  # *args, not an optional source: String.new(nil) stays a TypeError
  private def initialize(*args, encoding: nil, capacity: nil) # steep:ignore MethodArityMismatch
    __initialize_without_keywords(*args)
    # capacity only reserves memory in CRuby; it changes nothing here
    unless capacity.nil? || capacity.is_a?(Integer)
      raise TypeError, "no implicit conversion of #{capacity.class} into Integer"
    end
    force_encoding(encoding) unless encoding.nil?
    self
  end
end
