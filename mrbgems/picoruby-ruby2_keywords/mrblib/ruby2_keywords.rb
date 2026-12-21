# CRuby marks the keywords that a method or a Proc collects into *args,
# so that a later call with *args passes them as keywords again. The
# mruby VM has no such mark. These methods let a library that calls
# them load, and change nothing: the keywords stay a positional Hash,
# as in CRuby without ruby2_keywords.

class Module
  private def ruby2_keywords(*method_names)
    i = 0
    while i < method_names.size
      name = method_names[i]
      unless method_defined?(name) || private_method_defined?(name)
        raise NameError, "undefined method '#{name}' for #{inspect}"
      end
      i += 1
    end
    nil
  end
end

class Proc
  def ruby2_keywords
    self
  end
end
