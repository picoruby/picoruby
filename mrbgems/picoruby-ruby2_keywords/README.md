# picoruby-ruby2_keywords

This gem gives `Module#ruby2_keywords` and `Proc#ruby2_keywords` on the mruby VM.
The methods mark nothing.

CRuby libraries such as `delegate` call `ruby2_keywords` when they load.
Without the methods, the load stops with `NoMethodError`.

```ruby
require "delegate"   # delegate.rb: ruby2_keywords def method_missing(m, *args, &block)
```

## Usage

Add the gem to the build config:

```ruby
conf.gem core: "picoruby-ruby2_keywords"
```

The host build (`build_config/default.rb`) has the gem.

## Behavior

- `Module#ruby2_keywords` is private and returns `nil`.
  It raises `NameError` for a name with no method, as CRuby does.
- `Proc#ruby2_keywords` returns the receiver.

In CRuby, `ruby2_keywords` marks the keywords that a method collects into `*args`.
A later call with `*args` then passes them as keywords again.
The mruby VM has no such mark.
Thus the keywords stay a positional Hash, as in CRuby without `ruby2_keywords`.

```ruby
class Target
  def kw(a, b: 0) = [a, b]
end

class Forwarder
  def initialize(target) = @target = target
  ruby2_keywords def method_missing(m, *args, &block) = @target.__send__(m, *args, &block)
end

Forwarder.new(Target.new).kw(1, b: 2)
# CRuby:    => [1, 2]
# PicoRuby: ArgumentError (wrong number of arguments)
```

Do not rely on `ruby2_keywords` to forward keywords to a method that takes keywords.
