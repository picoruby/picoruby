module IoT
  # The RAM of the VM
  class Memory
    # The size of the largest free block in bytes, or nil if the VM does not
    # tell it. A large request, such as HTTPS, needs a large block.
    def free_block
      PicoRubyVM.memory_statistics[:max_free]
    rescue
      nil
    end
  end
end
