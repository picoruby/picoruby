# IO#nonblock (CRuby's io/nonblock) for the IO build. nonblock? and
# nonblock= are C (socket_io.c).
class IO
  unless method_defined?(:nonblock)
    # The block runs with the descriptor set to nonblock; the flag it had
    # before comes back afterwards, also when the block raises
    def nonblock(nonblock = true)
      saved = nonblock?
      self.nonblock = nonblock
      begin
        yield self
      ensure
        self.nonblock = saved
      end
    end
  end
end
