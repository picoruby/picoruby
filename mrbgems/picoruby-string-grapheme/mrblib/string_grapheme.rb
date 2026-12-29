class String
  # Yields each extended grapheme cluster, as in CRuby; an Enumerator
  # without a block
  def each_grapheme_cluster(&block)
    return to_enum(:each_grapheme_cluster) unless block
    clusters = grapheme_clusters
    i = 0
    while i < clusters.size
      block.call(clusters[i])
      i += 1
    end
    self
  end
end
