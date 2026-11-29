module AOTExternal
  def self.sum(a)
    s = 0
    i = 0
    while i < a.size
      s += a[i]
      i += 1
    end
    s
  end

  def self.clamp(x, lo, hi)
    return lo if x < lo
    return hi if x > hi
    x
  end

  def self.label(n)
    "n=" + n.to_s
  end
end
