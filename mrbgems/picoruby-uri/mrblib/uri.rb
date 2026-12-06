# ============================================================================
# URI Module - Simplified URI parsing and form encoding for HTTP/HTTPS URLs
#
# Extracted from picoruby-net-http so that microcontroller targets and
# picoruby.wasm share one implementation. The encoding side follows CRuby's
# URI.encode_www_form_component: bytes outside [A-Za-z0-9*-._] are
# percent-encoded byte-wise (so multibyte UTF-8 works), and a space becomes
# "+".
# ============================================================================
module URI
  # A URI reference, as CRuby's URI::Generic: an absolute URI, or a
  # relative reference ("/search?q=ruby", "page.html", "//host/x") with no
  # scheme. A part that is not there is nil; the path is "" then.
  class Generic
    attr_reader :scheme, :host, :port, :path, :query, :fragment

    def initialize(scheme, host, port, path, query = nil, fragment = nil)
      @scheme = scheme
      @host = host
      @port = port
      @path = path
      @query = query
      @fragment = fragment
    end

    def to_s
      url = ''
      scheme = @scheme
      url << scheme << ':' if scheme
      host = @host
      if host
        url << '//' << host
        port = @port
        url << ':' << port.to_s if port && port != default_port
      end
      url << @path
      query = @query
      url << '?' << query if query
      fragment = @fragment
      url << '#' << fragment if fragment
      url
    end

    def default_port
      nil
    end

    def relative?
      @scheme.nil?
    end

    def absolute?
      !relative?
    end
  end

  class HTTP < Generic
    def default_port
      80
    end

    def request_uri
      uri = @path.empty? ? '/' : @path
      uri += "?#{@query}" if @query
      uri
    end
  end

  class HTTPS < HTTP
    def default_port
      443
    end
  end

  # The name of the class of an http URI before URI::HTTP
  URIClass = HTTP

  # Parse a URI reference: an http or https URI, or a relative reference.
  # Another scheme raises ArgumentError.
  def self.parse(uri_string)
    unless uri_string
      raise ArgumentError, "URI string cannot be nil"
    end
    rest = uri_string

    # Extract fragment
    fragment = nil
    fragment_idx = rest.index('#')
    if fragment_idx
      fragment = rest.byteslice((fragment_idx + 1)..-1)
      rest = rest.byteslice(0, fragment_idx).to_s
    end

    # Extract query
    query = nil
    query_idx = rest.index('?')
    if query_idx
      query = rest.byteslice((query_idx + 1)..-1)
      rest = rest.byteslice(0, query_idx).to_s
    end

    # Extract scheme: a colon before the first slash ends it. A relative
    # path with a colon in its first segment must start with "./"
    # (RFC 3986 4.2), so "a:b" is a scheme too.
    scheme = nil
    colon_idx = rest.index(':')
    slash_idx = rest.index('/')
    if colon_idx && (slash_idx.nil? || colon_idx < slash_idx)
      scheme = rest.byteslice(0, colon_idx).to_s.downcase
      if scheme != 'http' && scheme != 'https'
        raise ArgumentError, "URI scheme must be http or https"
      end
      rest = rest.byteslice((colon_idx + 1)..-1).to_s
      unless rest.start_with?('//')
        raise ArgumentError, "URI must have a host after #{scheme}:"
      end
    end

    # Extract authority (host and port) after "//"
    host = nil
    port = nil
    if rest.start_with?('//')
      rest = rest.byteslice(2..-1).to_s
      slash_idx = rest.index('/')
      if slash_idx
        host_port = rest.byteslice(0, slash_idx).to_s
        rest = rest.byteslice(slash_idx..-1).to_s
      else
        host_port = rest
        rest = ''
      end
      colon_idx = host_port.index(':')
      if colon_idx
        host = host_port.byteslice(0, colon_idx).to_s
        port = parse_port(host_port.byteslice((colon_idx + 1)..-1).to_s)
      else
        host = host_port
      end
    end

    case scheme
    when 'http'
      HTTP.new(scheme, host.to_s, port || 80, rest.empty? ? '/' : rest, query, fragment)
    when 'https'
      HTTPS.new(scheme, host.to_s, port || 443, rest.empty? ? '/' : rest, query, fragment)
    else
      Generic.new(nil, host, port, rest, query, fragment)
    end
  end

  # The port after the colon of the authority; nil when it is empty (the
  # default port of the scheme)
  def self.parse_port(port_str)
    return nil if port_str.empty?
    port = 0
    port_bytes = port_str.bytes
    port_size = port_bytes.size
    i = 0
    while i < port_size
      b = port_bytes[i]
      if 48 <= b && b <= 57
        port = port * 10 + (b - 48)
      else
        raise ArgumentError, "URI port must be numeric"
      end
      i += 1
    end
    port
  end

  # Characters CRuby's encode_www_form_component leaves untouched. Note the
  # tilde IS encoded (%7E) by CRuby's form encoding, unlike RFC 3986
  # unreserved.
  # No .freeze here: mruby/c (FemtoRuby) has no String#freeze, and a raise
  # in the module body would silently skip every definition below it.
  FORM_SAFE = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789*-._"
  HEX_UPPER = "0123456789ABCDEF"

  # Encode one form component the way CRuby does: byte-wise %XX for
  # anything outside FORM_SAFE, space as "+". Non-strings are to_s'd first.
  def self.encode_www_form_component(str)
    s = str.to_s
    result = ''
    bytes = s.bytes
    size = bytes.size
    i = 0
    while i < size
      b = bytes[i]
      if b == 32
        result << '+'
      else
        c = b.chr
        if FORM_SAFE.include?(c)
          result << c
        else
          result << '%' << HEX_UPPER[b >> 4].to_s << HEX_UPPER[b & 15].to_s
        end
      end
      i += 1
    end
    result
  end

  # Encode form data. Accepts a Hash or an Array of [key, value] pairs.
  def self.encode_www_form(params)
    pairs = [] #: Array[String]
    if params.is_a?(Hash)
      keys = params.keys
      size = keys.size
      i = 0
      while i < size
        key = keys[i]
        value = params[key]
        encoded_key = encode_www_form_component(key)
        if value.nil?
          pairs << encoded_key
        elsif value.is_a?(Array)
          value_size = value.size
          j = 0
          while j < value_size
            item = value[j]
            if item.nil?
              pairs << ''
            else
              pairs << "#{encoded_key}=#{encode_www_form_component(item)}"
            end
            j += 1
          end
        else
          pairs << "#{encoded_key}=#{encode_www_form_component(value)}"
        end
        i += 1
      end
    else
      size = params.size
      i = 0
      while i < size
        pair = params[i]
        encoded_key = encode_www_form_component(pair[0])
        value = pair[1]
        if value.nil?
          pairs << encoded_key
        elsif value.is_a?(Array)
          value_size = value.size
          j = 0
          while j < value_size
            item = value[j]
            if item.nil?
              pairs << ''
            else
              pairs << "#{encoded_key}=#{encode_www_form_component(item)}"
            end
            j += 1
          end
        else
          pairs << "#{encoded_key}=#{encode_www_form_component(value)}"
        end
        i += 1
      end
    end
    pairs.join('&')
  end
end
