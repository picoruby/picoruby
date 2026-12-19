# picoruby-array-pop

This gem adds the count argument to `Array#pop` on the mruby VM.

`Array#pop` of mruby takes no argument.
CRuby libraries such as IRB call `Array#pop` with a count:

```ruby
cursor_pos_to_render, result, pointer, autocomplete_dialog = context.pop(4)   # irb/input-method.rb
```

This gem is temporary.
Remove it when `Array#pop` of mruby takes the count.

## Usage

Add the gem to the build config:

```ruby
conf.gem core: "picoruby-array-pop"
```

The host build (`build_config/default.rb`) has the gem.

## Behavior

- `pop(n)` removes the last `n` elements and returns them in a new array, in their order.
  When the array has fewer than `n` elements, it removes and returns all of them.
- The method converts `n` with `to_int`, as CRuby does.
  A value without `to_int` raises `TypeError`.
- A negative `n` raises `ArgumentError`.
- A frozen array raises `FrozenError`, also when `n` is zero.
- The gem wraps the `Array#pop` of mruby in Ruby.
  Thus each `Array#pop` costs one more method call.
