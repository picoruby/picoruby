# Array#pop of mruby takes no argument. CRuby also takes the number of
# elements to remove, and libraries such as IRB call it with one
# (`context.pop(4)` in irb/input-method.rb). This wraps the method of
# mruby and adds the count.

class Array
  alias __pop_without_count pop
  private :__pop_without_count

  def pop(*args)
    return __pop_without_count if args.empty?
    if 1 < args.size
      raise ArgumentError, "wrong number of arguments (given #{args.size}, expected 0..1)"
    end
    # @type var n: untyped
    n = args[0]
    if n.is_a?(Float)
      # mruby's Float has no to_int; mrb_as_int() truncates as to_i does
      n = n.to_i
    elsif !n.is_a?(Integer)
      unless n.respond_to?(:to_int)
        raise TypeError, "no implicit conversion of #{n.class} into Integer"
      end
      n = n.to_int
    end
    # as in CRuby, a frozen array raises even when nothing is removed
    raise FrozenError, "can't modify frozen Array: #{inspect}" if frozen?
    raise ArgumentError, "negative array size" if n < 0
    len = size
    n = len if len < n
    result = self[len - n, n]
    i = 0
    while i < n
      __pop_without_count
      i += 1
    end
    result
  end
end
