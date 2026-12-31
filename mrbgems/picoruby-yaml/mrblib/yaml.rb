#
# YAM library for PicoRuby
# This is a simple YAML library for PicoRuby.
# It is designed to be small and simple, not to be fast or complete.
#
# Author: Hitoshi HASUMI
# License: MIT
#

# for the !binary tag; mruby has String#unpack for it
require "base64" if RUBY_ENGINE == "mruby/c"

module YAML
  # The errors of CRuby's YAML (Psych)
  class Exception < ::RuntimeError; end
  class SyntaxError < Exception; end
  class BadAlias < Exception; end
  class AliasesNotEnabled < BadAlias; end
  class AnchorNotDefined < BadAlias; end
  class DisallowedClass < Exception; end

  ALIASES_NOT_ENABLED = "Alias parsing was not enabled. To enable it, pass `aliases: true` to `Psych::load` or `Psych::safe_load`."

  # load, safe_load and unsafe_load, and their _file forms, as CRuby's:
  # load takes a Symbol, safe_load only what permitted_classes names, and
  # both take an alias only with aliases: true. filename: is taken for
  # CRuby's sake; no error here names the file.
  def self.load(yaml, permitted_classes: [Symbol], permitted_symbols: [], aliases: false,
                filename: nil, fallback: nil, symbolize_names: false, freeze: false)
    safe_load(yaml, permitted_classes: permitted_classes, permitted_symbols: permitted_symbols,
              aliases: aliases, filename: filename, fallback: fallback,
              symbolize_names: symbolize_names, freeze: freeze)
  end

  def self.safe_load(yaml, permitted_classes: [], permitted_symbols: [], aliases: false,
                     filename: nil, fallback: nil, symbolize_names: false, freeze: false)
    doc = parse(read_text(yaml), aliases)
    # nil: there is no document
    return fallback if doc.nil?
    doc = doc[0]
    check_classes(doc, false, permitted_classes, permitted_symbols, true, false)
    finish(doc, symbolize_names, freeze)
  end

  def self.unsafe_load(yaml, filename: nil, fallback: false, symbolize_names: false, freeze: false)
    doc = parse(read_text(yaml), true)
    return fallback if doc.nil?
    doc = doc[0]
    finish(doc, symbolize_names, freeze)
  end

  def self.load_file(filename, permitted_classes: [Symbol], permitted_symbols: [], aliases: false,
                     fallback: nil, symbolize_names: false, freeze: false)
    load(read_file(filename), permitted_classes: permitted_classes,
         permitted_symbols: permitted_symbols, aliases: aliases, filename: filename,
         fallback: fallback, symbolize_names: symbolize_names, freeze: freeze)
  end

  def self.safe_load_file(filename, permitted_classes: [], permitted_symbols: [], aliases: false,
                          fallback: nil, symbolize_names: false, freeze: false)
    safe_load(read_file(filename), permitted_classes: permitted_classes,
              permitted_symbols: permitted_symbols, aliases: aliases, filename: filename,
              fallback: fallback, symbolize_names: symbolize_names, freeze: freeze)
  end

  def self.unsafe_load_file(filename, fallback: false, symbolize_names: false, freeze: false)
    unsafe_load(read_file(filename), filename: filename, fallback: fallback,
                symbolize_names: symbolize_names, freeze: freeze)
  end

  # dump(o, io = nil, options = {}), as CRuby's: written to io, if one is
  # given, and io returned. The options (in place of io, too) are taken
  # and not used.
  def self.dump(o, io = nil, options = nil)
    io = nil if io.is_a?(Hash)
    yaml = serialize(o)
    return yaml unless io
    io.write(yaml)
    io
  end

  # dump, except that it dumps no class but what YAML has (Hash, Array,
  # String, Integer, Float, true, false, nil) and permitted_classes:, and
  # no object twice unless aliases: true
  def self.safe_dump(o, io = nil, options = nil)
    if io.is_a?(Hash)
      options = io
      io = nil
    end
    options ||= {} #: Hash[Symbol, untyped]
    check_classes(o, true, options[:permitted_classes] || [], options[:permitted_symbols] || [],
                  options[:aliases] || false, options[:stringify_names] || false)
    # A Symbol key is dumped as its name, which is what stringify_names: asks
    dump(o, io)
  end

  # The tag tables of CRuby's YAML, for code that registers its classes in
  # them. No tag in a document is looked up here, and none but !binary is
  # read, so the block of a domain type is never called. Constants, as a
  # module of mruby/c holds no instance variable.
  LOAD_TAGS = {} #: Hash[String, String]
  DUMP_TAGS = {} #: Hash[untyped, String]
  DOMAIN_TYPES = {} #: Hash[String, [String, Proc?]]

  def self.load_tags
    LOAD_TAGS
  end

  def self.dump_tags
    DUMP_TAGS
  end

  def self.add_tag(tag, klass)
    load_tags[tag] = klass.to_s
    dump_tags[klass] = tag
  end

  def self.domain_types
    DOMAIN_TYPES
  end

  def self.add_domain_type(domain, type_tag, &block)
    key = "tag:#{domain}:#{type_tag}"
    domain_types[key] = [key, block]
    domain_types["tag:#{type_tag}"] = [key, block]
  end

  def self.add_builtin_type(type_tag, &block)
    key = "tag:yaml.org,2002:#{type_tag}"
    domain_types[key] = [key, block]
  end

  # Removes a domain type, not a tag of load_tags
  def self.remove_type(type_tag)
    domain_types.delete(type_tag)
  end

  # The text of a String, or of what an IO-like object reads
  def self.read_text(yaml)
    case yaml
    when String
      yaml
    else
      yaml.read
    end
  end

  def self.read_file(filename)
    File.open(filename, "r") do |file|
      file.read
    end
  end

  # Raises DisallowedClass for an object that safe_load (dumping false) or
  # safe_dump (dumping true) does not take, and, dumping without aliases,
  # BadAlias for a Hash or an Array met twice. A Hash or an Array met again
  # is not looked into again: an alias can make a document a cycle.
  def self.check_classes(root, dumping, permitted_classes, permitted_symbols, aliases, stringify_names)
    seen = {} #: Hash[Integer, bool]
    stack = [root] #: Array[untyped]
    while !stack.empty?
      obj = stack.pop
      if obj.is_a?(Hash) || obj.is_a?(Array)
        id = obj.object_id
        if seen[id]
          raise BadAlias, "Tried to dump an aliased object" if dumping && !aliases
          next
        end
        seen[id] = true
        if obj.is_a?(Hash)
          keys = obj.keys
          keys_size = keys.size
          i = 0
          while i < keys_size
            key = keys[i]
            stack.push(key) unless stringify_names && key.is_a?(Symbol)
            stack.push(obj[key])
            i += 1
          end
        else
          obj_size = obj.size
          i = 0
          while i < obj_size
            stack.push(obj[i])
            i += 1
          end
        end
      elsif obj.is_a?(Symbol)
        unless permitted_classes.include?(Symbol) &&
               (permitted_symbols.empty? || permitted_symbols.include?(obj))
          raise DisallowedClass, dumping ? "Tried to dump unspecified class: Symbol(#{obj.inspect})" :
                                           "Tried to load unspecified class: Symbol"
        end
      elsif dumping
        unless obj.is_a?(String) || obj.is_a?(Integer) || obj.is_a?(Float) ||
               obj == true || obj == false || obj.nil? || permitted_classes.include?(obj.class)
          raise DisallowedClass, "Tried to dump unspecified class: #{obj.class}"
        end
      end
    end
  end

  # symbolize_names: turns the String keys of each Hash into Symbols, in
  # place and in order; freeze: freezes every Hash, Array and String (mruby/c
  # has no frozen objects, so there it leaves them as they are)
  def self.finish(doc, symbolize_names, freeze)
    return doc unless symbolize_names || freeze
    seen = {} #: Hash[Integer, bool]
    stack = [doc] #: Array[untyped]
    while !stack.empty?
      obj = stack.pop
      if obj.is_a?(Hash)
        next if seen[obj.object_id]
        seen[obj.object_id] = true
        keys = obj.keys
        values = obj.values
        size = keys.size
        if symbolize_names
          obj.clear
          i = 0
          while i < size
            key = keys[i]
            key = key.to_sym if key.is_a?(String)
            obj[key] = values[i]
            i += 1
          end
          keys = obj.keys
        end
        i = 0
        while i < size
          stack.push(values[i])
          key = keys[i]
          key.freeze if freeze && key.is_a?(String) && key.respond_to?(:freeze)
          i += 1
        end
        obj.freeze if freeze && obj.respond_to?(:freeze)
      elsif obj.is_a?(Array)
        next if seen[obj.object_id]
        seen[obj.object_id] = true
        size = obj.size
        i = 0
        while i < size
          stack.push(obj[i])
          i += 1
        end
        obj.freeze if freeze && obj.respond_to?(:freeze)
      elsif freeze && obj.is_a?(String) && obj.respond_to?(:freeze)
        obj.freeze
      end
    end
    doc
  end

#  private

  # [the first document], or nil when there is none. With aliases false, an
  # alias raises AliasesNotEnabled.
  def self.parse(yaml_string, aliases = true)
    # &name: the node each anchor names, for *name and << to refer to
    anchors = {} #: Hash[String, untyped]
    # -1 keeps the empty lines at the end, which a |+ block has as its own
    lines = yaml_string.split("\n", -1)
    root = {} #: Hash[untyped, untyped]
    stack = [root] #: Array[untyped]
    indent_stack = [-1]
    # whether a key opened the container, and not a dash: its list may be at
    # the column of the key
    by_key = [false]
    # whether a line of the container was read; it is nil without one
    filled = [true]
    # the key of each container in the one it is in; nil in a list
    keys = [nil] #: Array[untyped]
    empty = true    # no document yet
    started = false # whether a line of its node was read
    # a scalar tag on a line before the first one of the node
    tag = nil #: String?

    li = 0
    while li < lines.size
      line = lines[li]
      li += 1
      line_strip = line.strip
      next if line_strip.empty? || line_strip.start_with?('#')
      if document_marker?(line, "...")
        break unless empty
        next
      elsif document_marker?(line, "---")
        break unless empty
        empty = false
        node = line_strip.byteslice(3, line_strip.bytesize - 3).to_s.strip
        node = drop_lone_tag(node, lines, li, -1, true).to_s
        next if node.empty? || node.start_with?('#')
        anchor = anchor_only(node)
        if anchor
          anchors[anchor] = root
          next
        end
        if node_start(node) == node.bytesize # of the node on the lines below
          tag = node
          next
        end
        node, li = parse_node(node, lines, li, -1, anchors, aliases)
        return [node]
      elsif empty && line.start_with?('%') # a directive
        next
      end
      empty = false

      indent = count_leading_spaces(line)
      is_list_item = line_strip == "-" || line_strip.start_with?("- ")

      if !started
        line_strip = drop_lone_tag(line_strip, lines, li, -1, true).to_s
        next if line_strip.empty?
        anchor = anchor_only(line_strip)
        if anchor # of the node on the lines below
          anchors[anchor] = root
          next
        end
        if node_start(line_strip) == line_strip.bytesize
          tag = line_strip
          next
        end
        started = true
        line_strip, li = join_flow_line(line_strip, lines, li) unless is_list_item
        if !is_list_item && !mapping_line?(line_strip)
          line_strip = "#{tag} #{line_strip}" if tag
          node, li = parse_node(line_strip, lines, li, -1, anchors, aliases)
          return [node]
        end
      end

      while indent <= indent_stack.last && 1 < stack.size
        break if is_list_item && by_key.last && indent == indent_stack.last
        replace_container(stack, keys, anchors, nil) unless filled.last
        merge_container(stack, keys)
        indent_stack.pop
        by_key.pop
        filled.pop
        keys.pop
        stack.pop
      end

      # after that loop, which may give an anchor the nil that a key names
      if is_list_item
        key, value = parse_list_item(line_strip)
      else
        key, value = split_key_value(line_strip, anchors, aliases)
      end
      value = nil if value&.start_with?("#") # a comment, and no value yet

      current_object = stack.last

      # The container was opened as an empty Hash before its first line. That
      # line is its value when it is no key and no list item.
      line_strip, li = join_flow_line(line_strip, lines, li) unless is_list_item || filled.last
      if !is_list_item && 1 < stack.size && current_object.is_a?(Hash) &&
         current_object.empty? && !mapping_line?(line_strip)
        line_strip = drop_lone_tag(line_strip, lines, li, indent_stack.last, by_key.last).to_s
        next if line_strip.empty?
        anchor = anchor_only(line_strip)
        if anchor
          anchors[anchor] = current_object
          next
        end
        node, li = parse_node(line_strip, lines, li, indent_stack.last, anchors, aliases)
        replace_container(stack, keys, anchors, node)
        merge_container(stack, keys)
        indent_stack.pop
        by_key.pop
        filled.pop
        keys.pop
        stack.pop
        next
      end
      filled[-1] = true

      if is_list_item
        if !current_object.is_a?(Array)
          # or that line shows the container is a list
          new_array = [] #: Array[untyped]
          replace_container(stack, keys, anchors, new_array)
          current_object = new_array
        end
        value, li = join_flow_line(value, lines, li) if value
        value = drop_lone_tag(value, lines, li, indent, false)
        anchor = anchor_only(value)
        if value.nil? || value.empty? || anchor
          new_item = {} #: Hash[untyped, untyped]
          current_object << new_item
          anchors[anchor] = new_item if anchor
          stack.push(new_item)
          indent_stack.push(indent)
          by_key.push(false)
          filled.push(false)
          keys.push(nil)
        elsif value == "-" || value.start_with?("- ")
          # `- - value` opens a list in the list. Read the rest of the line
          # again, as a line of that list at the column of its dash.
          new_item = {} #: Hash[untyped, untyped]
          current_object << new_item
          stack.push(new_item)
          indent_stack.push(indent)
          by_key.push(false)
          filled.push(false)
          keys.push(nil)
          li -= 1
          lines[li] = " " * (indent + line_strip.length - value.length) + value + space_at_end(line).to_s
        elsif block_header(value).nil? && mapping_line?(value)
          # `- key: value` opens a Hash item. Its other keys follow at
          # the column of this key, so the item stays on the stack at the
          # dash's indent and a key of a nested value at its own column.
          item_key, item_value = split_key_value(value, anchors, aliases)
          item_value = nil if item_value&.start_with?("#")
          key_indent = indent + line_strip.length - value.length
          item_value = drop_lone_tag(item_value, lines, li, key_indent, true)
          new_item = {} #: Hash[untyped, untyped]
          current_object << new_item
          stack.push(new_item)
          indent_stack.push(indent)
          by_key.push(false)
          filled.push(true)
          keys.push(nil)
          anchor = anchor_only(item_value)
          if item_value.nil? || item_value.empty? || anchor
            nested = {} #: Hash[untyped, untyped]
            new_item[item_key] = nested unless item_key == MERGE_KEY
            anchors[anchor] = nested if anchor
            stack.push(nested)
            indent_stack.push(key_indent)
            by_key.push(true)
            filled.push(false)
            keys.push(item_key)
          else
            node, li = parse_node(item_value, lines, li, key_indent, anchors, aliases)
            assign(new_item, item_key, node)
          end
        else
          node, li = parse_node(value, lines, li, indent, anchors, aliases)
          current_object << node
        end
      else
        value = drop_lone_tag(value, lines, li, indent, true)
        anchor = anchor_only(value)
        if value.nil? || value.empty? || anchor
          new_item = {} #: Hash[untyped, untyped]
          current_object[key] = new_item unless key == MERGE_KEY
          anchors[anchor] = new_item if anchor
          stack.push(new_item)
          indent_stack.push(indent)
          by_key.push(true)
          filled.push(false)
          keys.push(key)
        else
          node, li = parse_node(value, lines, li, indent, anchors, aliases)
          assign(current_object, key, node)
        end
      end
    end

    return nil if empty
    while 1 < stack.size
      replace_container(stack, keys, anchors, nil) unless filled.last
      merge_container(stack, keys)
      filled.pop
      keys.pop
      stack.pop
    end
    # A document whose first line is a list item replaced the root Hash.
    return [stack[0]] if started
    [tag ? parse_value(tag, anchors, aliases) : nil]
  end

  # whether line is mark, --- or ..., alone or with something after a space
  def self.document_marker?(line, mark)
    return false unless line.start_with?(mark)
    c = line.getbyte(3)
    c.nil? || c == 32 || c == 9 || c == 13
  end

  # whether the first line of a node is a `key: value` or `key:` of a
  # mapping; if not, it is a scalar or a flow collection
  def self.mapping_line?(string)
    start = node_start(string)
    first = string.getbyte(start)
    if first == 91 || first == 123 # [ {
      e = scan_flow(string, start)
      return false if 0 <= e && only_comment?(string, e + 1)
    end
    string = string.byteslice(start, string.bytesize - start).to_s if 0 < start
    mapping_item?(string)
  end

  # The index in value of its node, after its anchor and its tag
  def self.node_start(value)
    start = 0
    n = value.bytesize
    c = value.getbyte(0)
    while c == 38 || c == 33 # & !
      while start < n && c != 32 && c != 9
        start += 1
        c = value.getbyte(start)
      end
      while start < n && (c == 32 || c == 9)
        start += 1
        c = value.getbyte(start)
      end
    end
    start
  end

  # whether nothing but a comment is in string from i on
  def self.only_comment?(string, i)
    rest = string.byteslice(i, string.bytesize - i).to_s.strip
    rest.empty? || rest.getbyte(0) == 35
  end

  # The node that value starts, and the index of the line after it: a scalar
  # or a flow collection may go on from lines[li].
  # indent is the column of the key or the dash the node belongs to.
  def self.parse_node(value, lines, li, indent, anchors, aliases)
    value, li = join_tagged_line(value, lines, li, indent) if node_below?(value)
    header = block_header(value)
    unless header
      value, li = join_lines(value, lines, li, indent)
      return [parse_value(value, anchors, aliases), li]
    end
    text, li = parse_block_scalar(header[2], lines, li, indent)
    text = decode_binary(text) if binary_tag?(header[1])
    anchor = header[0]
    anchors[anchor] = text if anchor
    [text, li]
  end

  # A tag with its scalar on a line below, as one line
  def self.join_tagged_line(value, lines, li, indent)
    while node_below?(value)
      i = next_line(lines, li)
      break if lines.size <= i || count_leading_spaces(lines[i]) <= indent
      text = lines[i].strip
      text = strip_comment(text) if node_below?(text)
      value = "#{value} #{text}"
      li = i + 1
    end
    [value, li]
  end

  # whether value is an anchor or a tag, or both, and no node after them
  def self.node_below?(value)
    c = value.getbyte(0)
    return false unless c == 33 || c == 38 # ! &
    start = node_start(value)
    value.bytesize <= start || value.getbyte(start) == 35
  end

  # the index of the line from li on that is neither empty nor a comment
  def self.next_line(lines, li)
    while li < lines.size
      text = lines[li].strip
      break unless text.empty? || text.getbyte(0) == 35
      li += 1
    end
    li
  end

  # value without its tag, when the node is on the lines below: "" or the
  # anchor. A scalar tag stays, unless those lines are a list or a mapping:
  # they are deeper than indent, or for a key a list may be at its column.
  def self.drop_lone_tag(value, lines, li, indent, by_key)
    c = value&.getbyte(0)
    return value unless value && (c == 33 || c == 38) && node_below?(value) # ! &
    anchor = ""
    names = value.byteslice(0, node_start(value)).to_s.split(" ")
    i = 0
    while i < names.size
      name = names[i]
      if name.getbyte(0) == 38
        anchor = name
      elsif scalar_tag?(name)
        j = next_line(lines, li)
        while j < lines.size && node_below?(lines[j].strip)
          j = next_line(lines, j + 1)
        end
        return names.join(" ") if lines.size <= j
        text = lines[j].strip
        list = text == "-" || text.start_with?("- ")
        column = count_leading_spaces(lines[j])
        inside = indent < column || (list && by_key && indent == column)
        return names.join(" ") unless inside && (list || mapping_line?(text))
      end
      i += 1
    end
    anchor
  end

  def self.scalar_tag?(tag)
    tag == "!!str" || tag == "!!int" || tag == "!!float" || tag == "!!bool" ||
      tag == "!!null" || tag == "!ruby/symbol" || tag == "!ruby/sym" || binary_tag?(tag)
  end

  # The scalar or the flow collection that value starts, as one line, and the
  # index of the line after it.
  def self.join_lines(value, lines, li, indent)
    start = node_start(value)
    c = value.getbyte(start)
    if c == 91 || c == 123 # [ {
      join_flow(value, lines, li, start)
    elsif lines.size <= li
      [value, li]
    elsif c == 34 || c == 39 # " '
      join_quoted(value, lines, li, start + 1, c)
    elsif c.nil? || c == 42 || c == 35 # * #
      [value, li]
    else
      join_plain(value, lines, li, indent)
    end
  end

  # join_lines for a line that may be a flow collection or a key
  def self.join_flow_line(value, lines, li)
    start = node_start(value)
    c = value.getbyte(start)
    return [value, li] unless c == 91 || c == 123 # [ {
    join_flow(value, lines, li, start)
  end

  # The flow collection that opens at start goes on to the line that closes
  # it, less the comments. When text follows the bracket on the first line,
  # value is a plain scalar, and is returned as it is.
  def self.join_flow(value, lines, li, start)
    close = value.getbyte(start) == 91 ? 93 : 125
    out = "" << value
    line = lines[li - 1]
    pos = start + 1
    depth = 0
    quote = 0   # the quote of the scalar that the line ends in
    after = -1  # the index after the last quoted scalar
    breaks = 0
    i = li
    while i <= lines.size
      escaped = false # whether a \ escapes the line break
      n = out.bytesize
      while pos < n
        if quote != 0
          e = scan_quoted(out, pos, quote)
          if e < 0
            if e == -2 # as in join_quoted
              space = space_at_end(line)
              if space
                out << space
              else
                out = out.byteslice(0, n - 1).to_s
                escaped = true
              end
            end
            break
          end
          quote = 0
          pos = e
          after = e + 1
        else
          c = out.getbyte(pos)
          if c == 34 || c == 39
            quote = c if quote_opens?(out, pos, after)
          elsif c == 91 || c == 123
            depth += 1
          elsif (c == 93 || c == 125) && 0 < depth
            depth -= 1
          elsif c == close
            unless only_comment?(out, pos + 1)
              return [value, li] if i == li
              raise SyntaxError, "found text after the #{close.chr} of a flow collection"
            end
            return [out.byteslice(0, pos + 1).to_s, i]
          elsif c == 35 && comment_opens?(out, pos, after)
            out = out.byteslice(0, pos).to_s.strip
            break
          end
        end
        pos += 1
      end

      text = ""
      while text.empty?
        line = lines[i]
        if line.nil? || document_marker?(line, "---") || document_marker?(line, "...")
          raise SyntaxError, "did not find the #{close.chr} of a flow collection"
        end
        i += 1
        text = line.strip
        if text.empty?
          breaks += 1
        elsif quote == 0 && text.getbyte(0) == 35 # a line of comment
          text = ""
        end
      end
      if quote == 0
        # an empty line is a break only in a plain scalar, which may go on
        # with a : that no space follows
        c = text.getbyte(0)
        c = nil if c == 58 && 1 < text.bytesize && !blank?(text.getbyte(1))
        breaks = 0 if flow_indicator?(c) || flow_indicator?(out.getbyte(out.bytesize - 1))
        out << fold(breaks)
      elsif !escaped || 0 < breaks
        out << fold(breaks)
      end
      breaks = 0
      pos = out.bytesize
      out << text
    end
    [value, li]
  end

  # whether the # at i in a flow collection starts a comment, and is not a
  # character of a plain scalar, as in [a#b]. after is the index after the last
  # quoted scalar.
  def self.comment_opens?(string, i, after)
    c = string.getbyte(i - 1)
    return i - 1 == after if c == 58 # the : of a quoted key
    blank?(c) || flow_indicator?(c) || i == after
  end

  # The index of the bracket that closes the flow collection opening at
  # start; -1 when none does
  def self.scan_flow(string, start)
    close = string.getbyte(start) == 91 ? 93 : 125
    depth = 0
    after = -1 # the index after the last quoted scalar
    i = start + 1
    n = string.bytesize
    while i < n
      c = string.getbyte(i)
      if c == 34 || c == 39
        if quote_opens?(string, i, after)
          i = scan_quoted(string, i + 1, c)
          return -1 if i < 0
          after = i + 1
        end
      elsif c == 91 || c == 123
        depth += 1
      elsif (c == 93 || c == 125) && 0 < depth
        depth -= 1
      elsif c == close
        return i
      end
      i += 1
    end
    -1
  end

  # whether the quote at i in a flow collection opens a scalar, and is not a
  # character of a plain one, as in [don't]: only an indicator, an anchor or
  # a tag is before it. after is as in comment_opens?.
  def self.quote_opens?(string, i, after)
    while true
      i -= 1
      spaced = blank?(string.getbyte(i))
      while 0 <= i && blank?(string.getbyte(i))
        i -= 1
      end
      return true if i < 0
      c = string.getbyte(i)
      # the : of a key: a space is after it, or a quoted key before it
      return spaced || i == after if c == 58
      return true if flow_indicator?(c)
      return false unless spaced
      first = c
      # a : is in the word, as in &a:b, but for the one of a quoted key
      while 0 <= i && !blank?(c) && (c == 58 ? i != after : !flow_indicator?(c))
        first = c
        i -= 1
        c = string.getbyte(i)
      end
      return false unless first == 38 || first == 33 # & !
      i += 1
    end
    false
  end

  def self.blank?(c)
    c == 32 || c == 9 || c == 10
  end

  # [ ] { } , and the : of a key
  def self.flow_indicator?(c)
    c == 44 || c == 91 || c == 93 || c == 123 || c == 125 || c == 58
  end

  # What stands for the line break before a line of a scalar: a space, or a
  # break for each empty line between
  def self.fold(breaks)
    breaks == 0 ? " " : "\n" * breaks
  end

  # A plain scalar goes on in the lines deeper than indent, up to a comment.
  # A `key: value` cannot be in it, and is read as a line of its own.
  def self.join_plain(value, lines, li, indent)
    if 0 <= indent
      # text at the column of indent ends it: the most common next line
      c = lines[li].getbyte(indent)
      return [value, li] if c && 32 < c
    end
    return [value, li] unless strip_comment(value) == value
    out = "" << value
    breaks = 0
    i = li
    while i < lines.size
      line = lines[i]
      i += 1
      text = line.strip
      if text.empty?
        breaks += 1
        next
      end
      break if text.getbyte(0) == 35 || count_leading_spaces(line) <= indent
      break if indent < 0 && (document_marker?(line, "---") || document_marker?(line, "..."))
      break if mapping_item?(text)
      plain = strip_comment(text)
      out << fold(breaks) << plain
      breaks = 0
      li = i
      break unless plain == text
    end
    [out, li]
  end

  # A scalar in the quote q goes on to the line that closes it. value is
  # returned as it is when none does, or when text follows the quote there: it
  # may be the opening quote of another value.
  def self.join_quoted(value, lines, li, start, q)
    e = scan_quoted(value, start, q)
    return [value, li] if 0 <= e
    out = ""
    text = value
    line = lines[li - 1]
    breaks = 0
    i = li
    while i <= lines.size
      # a \ at the end escapes the space after it, or else the line break,
      # and then neither of them is in the text
      escaped = false
      if e == -2
        space = space_at_end(line)
        if space
          text += space
        else
          text = text.byteslice(0, text.bytesize - 1).to_s
          escaped = true
        end
      end
      out << text

      text = ""
      while text.empty?
        return [value, li] if lines.size <= i
        line = lines[i]
        return [value, li] if document_marker?(line, "---") || document_marker?(line, "...")
        i += 1
        text = line.strip
        breaks += 1 if text.empty?
      end
      out << fold(breaks) unless escaped && breaks == 0
      breaks = 0
      e = scan_quoted(text, 0, q)
      if 0 <= e
        rest = text.byteslice(e + 1, text.bytesize - e - 1).to_s.strip
        return [value, li] unless rest.empty? || rest.start_with?("#")
        return [out << text, i]
      end
    end
    [value, li]
  end

  # The space or the tab that strip takes first from the end of line, and that
  # a \ before it escapes; nil when there is none
  def self.space_at_end(line)
    c = line.getbyte(count_leading_spaces(line) + line.strip.bytesize)
    return " " if c == 32
    c == 9 ? "\t" : nil
  end

  # [anchor, tag, indicators] of the header of a block scalar, as in
  # `&name !tag |2-`, where the anchor and the tag may be nil. nil for any
  # other value.
  def self.block_header(value)
    anchor = nil
    tag = nil
    rest = value
    first = rest.getbyte(0)
    while first == 38 || first == 33 # & !
      parts = rest.split(" ", 2)
      if first == 38
        anchor = parts[0].byteslice(1, parts[0].bytesize - 1).to_s
      else
        tag = parts[0]
      end
      rest = parts[1].to_s.strip
      first = rest.getbyte(0)
    end
    return nil unless first == 124 || first == 62 # | >
    rest = strip_comment(rest)
    n = rest.bytesize
    return nil if 3 < n
    i = 1
    while i < n
      c = rest.getbyte(i).to_i
      return nil unless c == 43 || c == 45 || (49 <= c && c <= 57) # + - 1..9
      i += 1
    end
    [anchor, tag, rest]
  end

  # The text of the block scalar on the lines from lines[li], and the index
  # of the line after it. It takes the lines deeper than indent, less the
  # indentation of its first line, or less the one the indicators give.
  # | keeps the line breaks, and > makes a space of a break between two
  # lines at that indentation. The breaks at the end come down to one, to
  # none with -, and stay with +.
  def self.parse_block_scalar(indicators, lines, li, indent)
    folded = indicators.getbyte(0) == 62
    chomping = 0
    block_indent = -1 # not known yet
    i = 1
    n = indicators.bytesize
    while i < n
      c = indicators.getbyte(i).to_i
      if c == 43 || c == 45
        chomping = c
      else
        block_indent = (indent < 0 ? 0 : indent) + c - 48
      end
      i += 1
    end

    out = ""
    breaks = 0          # the empty lines since the last line of text
    started = false     # whether a line of text was read
    prev_deeper = false # whether that line starts with a space
    ended = false       # whether a line break ends that line
    last = lines.size - 1
    while li <= last
      line = lines[li]
      break if indent < 0 && (document_marker?(line, "---") || document_marker?(line, "..."))
      size = line.bytesize
      size -= 1 if 0 < size && line.getbyte(size - 1) == 13 # CRLF
      spaces = 0
      while spaces < size && line.getbyte(spaces) == 32
        spaces += 1
      end
      if spaces == size && (block_indent < 0 || size <= block_indent)
        # nothing ends the last one, which is what follows the last line break
        breaks += 1 if li < last
      else
        if block_indent < 0
          break if spaces <= indent
          block_indent = spaces
        end
        break if spaces < block_indent
        c = line.getbyte(block_indent)
        deeper = c == 32 || c == 9
        if !started
          out << "\n" * breaks
        elsif !folded || deeper || prev_deeper
          out << "\n" * (breaks + 1)
        elsif breaks == 0
          out << " "
        else
          out << "\n" * breaks
        end
        out << line.byteslice(block_indent, size - block_indent).to_s
        breaks = 0
        started = true
        prev_deeper = deeper
        ended = li < last
      end
      li += 1
    end

    out << "\n" if ended && chomping != 45
    out << "\n" * breaks if chomping == 43
    [out, li]
  end

  def self.binary_tag?(tag)
    tag == "!binary" || tag == "!!binary"
  end

  # The bytes that the Base64 text of a !binary value stands for
  def self.decode_binary(text)
    return Base64.decode64(text) if RUBY_ENGINE == "mruby/c"
    text.unpack("m")[0].to_s
  end

  # "&name" with nothing after it: the anchor of the block collection on
  # the lines below. nil for anything else.
  def self.anchor_only(value)
    return nil unless value && value.getbyte(0) == 38 # &
    value = strip_comment(value)
    return nil if value.include?(" ") || value.include?("\t")
    value.byteslice(1, value.bytesize - 1).to_s
  end

  # The Hash on top of the stack turned out to be node: put node there, and
  # where its parent and its anchor hold it.
  def self.replace_container(stack, keys, anchors, node)
    if 1 < stack.size
      parent = stack[-2]
      if parent.is_a?(Hash)
        parent[keys[-1]] = node unless keys[-1] == MERGE_KEY
      elsif parent.is_a?(Array)
        parent[parent.size - 1] = node
      end
    end
    replace_anchor(anchors, stack[-1], node)
    stack[-1] = node
  end

  # A Hash opened for a block collection turned out to be another object; an
  # anchor on it names that one.
  def self.replace_anchor(anchors, old_object, new_object)
    # object_id, as mruby/c has no equal?: the very object, not an equal one
    old_id = old_object.object_id
    names = anchors.keys
    names_size = names.size
    i = 0
    while i < names_size
      name = names[i]
      anchors[name] = new_object if anchors[name].object_id == old_id
      i += 1
    end
  end

  # The container on top of the stack is read: merge it into the Hash it is
  # in, if its key is a merge key. It was not put there before, where an
  # alias in it could see it.
  def self.merge_container(stack, keys)
    assign(stack[-2], MERGE_KEY, stack[-1]) if keys.last == MERGE_KEY
  end

  # What a plain << reads as while a document is parsed. Any other key is a
  # String, and so is a << that is quoted or has the tag !!str.
  MERGE_KEY = :<<

  def self.all_hashes?(list)
    i = 0
    size = list.size
    while i < size
      return false unless list[i].is_a?(Hash)
      i += 1
    end
    true
  end

  # hash[key] = value, except that a merge key merges the Hash it is given,
  # or each Hash of a list of them, the first one winning, into hash
  def self.assign(hash, key, value)
    if key != MERGE_KEY
      hash[key] = value
    elsif value.is_a?(Hash)
      # an alias can name hash itself: that changes nothing
      hash.merge!(value) unless hash.object_id == value.object_id
    elsif value.is_a?(Array) && all_hashes?(value)
      # into another Hash first, as one of them can be hash itself
      merged = {} #: Hash[untyped, untyped]
      i = value.size - 1
      while 0 <= i
        merged.merge!(value[i])
        i -= 1
      end
      hash.merge!(merged)
    else # nothing to merge
      hash["<<"] = value
    end
  end

  # A scalar, a quoted string ("..." with escapes, '...' with ''), a flow
  # sequence or mapping, ~ (nil), a :symbol or !binary, as Psych reads them; a
  # # comment after a plain value is not part of it. `anchors` holds the
  # nodes *name and &name refer to, while a document is parsed; with
  # aliases false, *name raises AliasesNotEnabled.
  def self.parse_value(value, anchors = nil, aliases = true)
    value = value.strip
    first = value.getbyte(0)
    if first == 42 && anchors # *alias: the very node the anchor names
      raise AliasesNotEnabled, ALIASES_NOT_ENABLED unless aliases
      name = strip_comment(value)
      name = name.byteslice(1, name.bytesize - 1).to_s
      unless anchors.has_key?(name)
        raise AnchorNotDefined, "An alias referenced an unknown anchor: #{name}"
      end
      return anchors[name]
    elsif first == 38 && anchors # &anchor value
      parts = value.split(" ", 2)
      name = parts[0].byteslice(1, parts[0].bytesize - 1).to_s
      rest = parts[1]
      node = rest.nil? || rest.empty? ? nil : parse_value(rest, anchors, aliases)
      anchors[name] = node
      return node
    elsif first == 33 # !tag value
      parts = value.split(" ", 2)
      return parse_tagged(parts[0], parts[1].to_s.strip, anchors, aliases)
    end
    if first == 34 # "
      r = parse_double_quoted(value)
      return r if r
    elsif first == 39 # '
      r = parse_single_quoted(value)
      return r if r
    elsif first == 91 # [
      r = parse_flow(value, 93, anchors, aliases)
      return r if r
    elsif first == 123 # {
      r = parse_flow(value, 125, anchors, aliases)
      return r if r
    end
    parse_plain(strip_comment(value))
  end

  # The node text after tag. A tag that is not known here is as none.
  def self.parse_tagged(tag, text, anchors, aliases)
    first = text.getbyte(0)
    if first == 38 && anchors # !tag &anchor value
      rest = text.split(" ", 2)
      return parse_value("#{rest[0]} #{tag} #{rest[1]}", anchors, aliases)
    end
    symbol = tag == "!ruby/symbol" || tag == "!ruby/sym"
    if binary_tag?(tag) || ((symbol || tag == "!!str") && first != 91 && first != 123)
      # text, whatever a plain value of it reads as
      text = quoted?(text) ? parse_value(text).to_s : strip_comment(" " + text).strip
      return text.to_sym if symbol
      return binary_tag?(tag) ? decode_binary(text) : text
    end
    return nil if text.empty? || first == 35
    return text if first == 33 # a node has one tag
    node = parse_value(text, anchors, aliases)
    if scalar_tag?(tag)
      node = node.empty? ? nil : parse_plain(node) if quoted?(text) && node.is_a?(String)
      node = node.to_f if tag == "!!float" && node.is_a?(Integer)
    end
    node
  end

  # What a plain scalar reads as
  def self.parse_plain(value)
    return nil if value == "~"
    first = value.getbyte(0)
    # :name is a Symbol; :8080 and ::1 stay Strings
    second = value.getbyte(1)
    if first == 58 && second && !value.include?(" ") && !value.include?("\n") &&
       (second == 95 || (65 <= second && second <= 90) || (97 <= second && second <= 122))
      return value.byteslice(1, value.bytesize - 1).to_s.to_sym
    end
    if is_integer?(value)
      parse_integer(value)
    elsif is_float?(value)
      value.to_f
    elsif is_boolean?(value)
      value.downcase == 'true'
    elsif is_null?(value)
      nil
    else
      special_float(value) || value
    end
  end

  def self.serialize(object, indent = 0)
    case object
    when Hash
      return "{}" if object.empty?
      yaml = ""
      keys = object.keys
      ki = 0
      while ki < keys.size
        key = keys[ki]
        value = object[key]
        key = key.to_s if key.is_a?(Symbol) # a key loads as a String
        if key == "<<" # no merge key
          key = '!!str "<<"'
        elsif key.is_a?(String) && !plain_key?(key)
          key = quote(key)
        end
        yaml << "#{' ' * indent}#{key}:"
        if value.nil?
          yaml << " null\n"
        elsif (value.is_a?(Hash) || value.is_a?(Array)) && !value.empty?
          yaml << "\n" + serialize(value, indent + 2)
        else
          yaml << " #{serialize(value)}\n"
        end
        ki += 1
      end
      yaml
    when Array
      return "[]" if object.empty?
      yaml = ""
      # @type var object: Array
      ai = 0
      while ai < object.size
        item = object[ai]
        # @type var item: Hash[untyped, untyped] | Array[untyped]
        yaml << "#{' ' * indent}- "
        if item.nil?
          yaml << "null\n"
        elsif (item.is_a?(Hash) || item.is_a?(Array)) && !item.empty?
          yaml << "\n" + serialize(item, indent + 2)
        else
          yaml << "#{serialize(item)}\n"
        end
        ai += 1
      end
      yaml
    when String
      plain?(object) ? object : quote(object)
    when Float
      serialize_float(object)
    when Symbol
      name = object.to_s
      plain_symbol?(name) ? ":#{name}" : "!ruby/symbol #{quote(name)}"
    else
      object.to_s
    end
  end

  # The first characters that make a plain value something else
  INDICATORS = "[]{}*&:~\"'#!|>%@`,"

  # whether the String s, written as it is, loads back as itself
  def self.plain?(s)
    return false if s.empty? || s != s.strip
    return false if INDICATORS.include?(s.byteslice(0, 1).to_s)
    return false if (s.start_with?("- ") || s.start_with?("? ") || s == "-" || s == "?")
    return false if s.include?(" #") || s.include?(": ") || s.end_with?(":")
    return false if other_value_in_psych?(s)
    i = 0
    n = s.bytesize
    while i < n
      return false if s.getbyte(i).to_i < 32
      i += 1
    end
    parse_value(s) == s
  end

  # whether Psych (YAML 1.1) may read s as a value other than a String, so
  # that a dumped file loads the same on a host. A number, a date or a time
  # starts with a digit, a sign or a dot, and yes, no, on and off are
  # booleans there. A String quoted without need still loads as itself.
  def self.other_value_in_psych?(s)
    first = s.getbyte(0).to_i
    return true if (48 <= first && first <= 57) || first == 43 || first == 45 || first == 46
    word = s.downcase
    word == "yes" || word == "no" || word == "on" || word == "off"
  end

  # whether :name, written as it is, loads as that Symbol
  def self.plain_symbol?(name)
    return false if name.include?(":") || name.include?("#")
    i = 0
    n = name.bytesize
    while i < n
      return false if name.getbyte(i).to_i <= 32
      i += 1
    end
    parse_plain(":#{name}") == name.to_sym
  end

  # a line starting with - is a list item; a key with a : in it needs no
  # quotes, but reads better with them
  def self.plain_key?(s)
    plain?(s) && !s.include?(":") && !s.start_with?("-")
  end

  HEX_DIGITS = "0123456789abcdef"

  # s as a "..." scalar that parse_double_quoted reads back
  def self.quote(s)
    out = '"'
    i = 0
    n = s.bytesize
    while i < n
      c = s.getbyte(i).to_i
      if c == 34 then out << '\\"'
      elsif c == 92 then out << '\\\\'
      elsif c == 10 then out << '\\n'
      elsif c == 9 then out << '\\t'
      elsif c == 13 then out << '\\r'
      elsif c < 32 then out << '\\x' << HEX_DIGITS[c >> 4].to_s << HEX_DIGITS[c & 15].to_s
      else out << s.byteslice(i, 1).to_s
      end
      i += 1
    end
    out << '"'
  end

  def self.count_leading_spaces(string)
    string.length - string.lstrip.length
  end

  def self.split_key_value(string, anchors, aliases)
    case string.getbyte(0)
    when 34, 39, 38, 33, 42, 91, 123 # " ' & ! * [ {
      pair = split_pair(string)
      return [parse_key(pair[0], anchors, aliases), pair[1]] if pair
    end
    parts = string.split(':', 2)
    key = parts[0]
    value = parts[1]
    c = value&.getbyte(0)
    if c && c != 32 && c != 9 # the : is in the key, if another one ends it
      e = key_end(string)
      if e
        key = string.byteslice(0, e).to_s
        value = string.byteslice(e + 1, string.bytesize - e - 1)
      end
    end
    key = key.strip
    if quoted?(key)
      key = parse_value(key).to_s
    elsif key == "<<"
      key = MERGE_KEY
    end
    [key, value&.strip]
  end

  # the index of the first : with a space, a tab or nothing after it, which
  # ends a plain key; nil when none does, or a comment starts before it
  def self.key_end(string)
    i = 0
    n = string.bytesize
    before = 0
    while i < n
      c = string.getbyte(i)
      if c == 58
        after = string.getbyte(i + 1)
        return i if after.nil? || after == 32 || after == 9
      elsif c == 35 && (before == 32 || before == 9)
        return nil
      end
      before = c
      i += 1
    end
    nil
  end

  def self.quoted?(string)
    first = string.getbyte(0)
    first == 34 || first == 39
  end

  # the index of the quote that closes the quoted scalar string starts
  # with; nil when none does
  def self.quote_end(string)
    e = scan_quoted(string, 1, string.getbyte(0))
    e < 0 ? nil : e
  end

  # the index of the quote q that closes a scalar whose text goes on at i;
  # when none does, -1, or -2 if a \ escapes the end of the string
  def self.scan_quoted(string, i, q)
    n = string.bytesize
    while i < n
      c = string.getbyte(i)
      if c == 92 && q == 34 # an escape in "..."
        i += 2
      elsif c == q
        return i unless q == 39 && string.getbyte(i + 1) == 39 # '' in '...'
        i += 2
      else
        i += 1
      end
    end
    n < i ? -2 : -1
  end

  # whether the text of a list item is a `key: value` or `key:` mapping
  # item; a quoted key is one when a : follows its closing quote
  def self.mapping_item?(value)
    if quoted?(value)
      e = quote_end(value)
      return false unless e
      e += 1
      while blank?(value.getbyte(e))
        e += 1
      end
      return false unless value.getbyte(e) == 58 # :
      c = value.getbyte(e + 1)
      c.nil? || c == 32 || c == 9
    else
      value = strip_comment(value)
      value.include?(': ') || value.include?(":\t") || value.end_with?(':')
    end
  end

  # plain text up to a # after a space or a tab, which starts a comment
  def self.strip_comment(value)
    i = 1
    n = value.bytesize
    while i < n
      if value.getbyte(i) == 35 # "#"
        c = value.getbyte(i - 1)
        return value.byteslice(0, i - 1).to_s.strip if c == 32 || c == 9
      end
      i += 1
    end
    value
  end

  # "..." with its escapes; nil when no quote closes it
  def self.parse_double_quoted(value)
    out = ""
    i = 1
    n = value.bytesize
    while i < n
      c = value.getbyte(i)
      return out if c == 34
      if c == 92 # backslash
        i += 1
        e = value.getbyte(i)
        if e == 110 then out << "\n"
        elsif e == 116 then out << "\t"
        elsif e == 114 then out << "\r"
        elsif e == 48 then out << "\0"
        elsif e == 101 then out << "\e"
        elsif e == 97 then out << "\a"
        elsif e == 98 then out << "\b"
        elsif e == 102 then out << "\f"
        elsif e == 118 then out << "\v"
        elsif e == 120 || e == 117 || e == 85 # \xXX \uXXXX \UXXXXXXXX
          len = e == 120 ? 2 : (e == 117 ? 4 : 8)
          hex = value.byteslice(i + 1, len).to_s
          out << utf8_char(hex.to_i(16))
          i += len
        else
          out << value.byteslice(i, 1).to_s
        end
      else
        out << value.byteslice(i, 1).to_s
      end
      i += 1
    end
    nil
  end

  # '...' where '' stands for '; nil when no quote closes it
  def self.parse_single_quoted(value)
    out = ""
    i = 1
    n = value.bytesize
    while i < n
      c = value.getbyte(i)
      if c == 39
        return out unless value.getbyte(i + 1) == 39
        out << "'"
        i += 2
        next
      end
      out << value.byteslice(i, 1).to_s
      i += 1
    end
    nil
  end

  # [a, b] or {k: v}, items split at commas outside quotes and brackets;
  # nil when nothing closes it
  def self.parse_flow(value, close, anchors, aliases = true)
    items = [] #: Array[String]
    depth = 0
    after = -1 # the index after the last quoted scalar
    start = 1
    i = 1
    n = value.bytesize
    while i < n
      c = value.getbyte(i)
      if c == 34 || c == 39
        if quote_opens?(value, i, after)
          i = scan_quoted(value, i + 1, c)
          return nil if i < 0
          after = i + 1
        end
      elsif c == 91 || c == 123
        depth += 1
      elsif (c == 93 || c == 125) && 0 < depth
        depth -= 1
      elsif c == close && depth == 0
        items << value.byteslice(start, i - start).to_s
        break
      elsif c == 44 && depth == 0 # ,
        items << value.byteslice(start, i - start).to_s
        start = i + 1
      end
      i += 1
    end
    return nil if n <= i
    # text after the closing bracket: a plain value, not a flow collection
    return nil unless only_comment?(value, i + 1)
    if close == 93
      list = [] #: Array[untyped]
      j = 0
      while j < items.size
        item = items[j].strip
        pair = item.include?(":") ? split_pair(item) : nil
        if pair # [key: value] is a list of a Hash
          hash = {} #: Hash[untyped, untyped]
          assign_pair(hash, pair[0], pair[1], anchors, aliases)
          list << hash
        elsif !item.empty? || j < items.size - 1
          # [] and the empty item after a trailing comma are no item
          list << parse_value(item, anchors, aliases)
        end
        j += 1
      end
      list
    else
      hash = {} #: Hash[untyped, untyped]
      j = 0
      while j < items.size
        item = items[j].strip
        unless item.empty?
          pair = split_pair(item)
          # {a:1} is read as {a: 1}
          pair ||= split_key_value(item, anchors, aliases) unless quoted?(item) || 0 < node_start(item)
          assign_pair(hash, pair ? pair[0] : item, pair ? pair[1].to_s : "", anchors, aliases)
        end
        j += 1
      end
      hash
    end
  end

  # The key and the value of a line or of an item of a flow collection; nil
  # when it is not a pair. A : ends a plain key when a space or nothing follows
  # it, and a quoted key or a flow collection in any case.
  def self.split_pair(item)
    start = node_start(item)
    first = item.getbyte(start)
    if first == 34 || first == 39 || first == 91 || first == 123 # " ' [ {
      e = first < 91 ? scan_quoted(item, start + 1, first) : scan_flow(item, start)
      return nil if e < 0
      e += 1
      while blank?(item.getbyte(e))
        e += 1
      end
      return nil unless item.getbyte(e) == 58
    else
      rest = 0 < start ? item.byteslice(start, item.bytesize - start).to_s : item
      e = key_end(rest)
      return nil unless e
      e += start
    end
    [item.byteslice(0, e).to_s.strip, item.byteslice(e + 1, item.bytesize - e - 1).to_s.strip]
  end

  def self.assign_pair(hash, key, value, anchors, aliases)
    key = parse_key(key, anchors, aliases) if key.is_a?(String)
    assign(hash, key, value.empty? ? nil : parse_value(value, anchors, aliases))
  end

  # A key is a String, without its tag, or MERGE_KEY; its anchor names the
  # value it reads as
  def self.parse_key(key, anchors, aliases)
    start = node_start(key)
    if 0 < start
      text = false
      names = key.byteslice(0, start).to_s.split(" ")
      # for the anchor, or the text of a !binary key
      node = parse_value(key, anchors, aliases) if key.getbyte(0) == 38 || 1 < names.size || binary_tag?(names[0])
      i = 0
      while i < names.size
        return node.to_s if binary_tag?(names[i])
        text = true if names[i] == "!!str"
        i += 1
      end
      key = key.byteslice(start, key.bytesize - start).to_s
      return key if text && key == "<<"
    end
    return parse_value(key, anchors, aliases).to_s if quoted?(key) || key.getbyte(0) == 42 # *
    key == "<<" ? MERGE_KEY : key
  end

  # The UTF-8 character of codepoint cp. On mruby, Integer#chr gives a binary
  # string from 0x80 on, which makes the string it is appended to binary too,
  # so an escaped U+3042 would count 3 characters. mruby/c has no pack('U')
  # and no encodings.
  def self.utf8_char(cp)
    if 0x10ffff < cp || (0xd800 <= cp && cp <= 0xdfff)
      raise ArgumentError, "found invalid Unicode character escape code"
    end
    return [cp].pack('U') unless RUBY_ENGINE == "mruby/c"
    if cp < 0x80
      cp.chr
    elsif cp < 0x800
      (0xc0 | (cp >> 6)).chr + (0x80 | (cp & 0x3f)).chr
    elsif cp < 0x10000
      (0xe0 | (cp >> 12)).chr + (0x80 | ((cp >> 6) & 0x3f)).chr + (0x80 | (cp & 0x3f)).chr
    else
      (0xf0 | (cp >> 18)).chr + (0x80 | ((cp >> 12) & 0x3f)).chr +
        (0x80 | ((cp >> 6) & 0x3f)).chr + (0x80 | (cp & 0x3f)).chr
    end
  end

  def self.parse_list_item(string)
    parts = string.split(' ', 2)
    [nil, parts[1]&.strip]
  end

  # the index after the digits from i on
  def self.skip_digits(string, i)
    while c = string.getbyte(i)
      break unless 48 <= c && c <= 57
      i += 1
    end
    i
  end

  # digits, with a sign or not
  def self.is_integer?(string)
    c = string.getbyte(0)
    i = c == 43 || c == 45 ? 1 : 0
    e = skip_digits(string, i)
    i < e && e == string.bytesize
  end

  # The Integer, or the String as it is when mruby/c has no such Integer: its
  # to_i gives another number then.
  def self.parse_integer(string)
    integer = string.to_i
    n = string.bytesize
    return integer if n < 10
    c = string.getbyte(0)
    i = c == 43 || c == 45 ? 1 : 0
    while string.getbyte(i) == 48 && i < n - 1
      i += 1
    end
    digits = string.byteslice(i, n - i).to_s
    digits = "-#{digits}" if integer < 0
    integer.to_s == digits && (integer < 0) == (c == 45 && integer != 0) ? integer : string
  end

  # digits with a point before, in or after them, then an exponent or not.
  # As Psych has it, a number needs the point and an exponent its sign to be
  # a Float: 1e+3 and 1.0e3 are Strings.
  def self.is_float?(string)
    c = string.getbyte(0)
    i = c == 43 || c == 45 ? 1 : 0
    point = skip_digits(string, i)
    return false if string.getbyte(point) != 46
    e = skip_digits(string, point + 1)
    return false if e == i + 1 # no digit
    c = string.getbyte(e)
    if c == 69 || c == 101 # E e
      c = string.getbyte(e + 1)
      return false if c != 43 && c != 45
      i = e + 2
      e = skip_digits(string, i)
      return false if e == i
    end
    e == string.bytesize
  end

  # .inf and .nan; nil for any other value
  def self.special_float(string)
    n = string.bytesize
    return nil if n < 4 || 5 < n
    case string.downcase
    when ".inf", "+.inf" then 1.0 / 0
    when "-.inf" then -1.0 / 0
    when ".nan" then 0.0 / 0
    end
  end

  # A Float so that it loads as one: with a point, which mruby/c leaves out
  # of 1e+20, and .inf and .nan as YAML has them. NaN is the Float that is
  # not equal to itself; mruby/c has no nan?.
  def self.serialize_float(f)
    return ".nan" if f != f
    return f < 0 ? "-.inf" : ".inf" if f == 1.0 / 0 || f == -1.0 / 0
    s = f.to_s
    return s if s.include?(".")
    parts = s.split("e", 2)
    parts[1] ? "#{parts[0]}.0e#{parts[1]}" : "#{s}.0"
  end

  def self.is_boolean?(string)
    string.downcase == 'true' || string.downcase == 'false'
  end

  def self.is_null?(string)
    string.downcase == 'null'
  end
end

class Object
  def self.yaml_tag(url)
    YAML.add_tag(url, self)
  end

  # YAML.dump(self); the options are taken and not used, as dump's
  def to_yaml(options = nil)
    YAML.dump(self)
  end
end
