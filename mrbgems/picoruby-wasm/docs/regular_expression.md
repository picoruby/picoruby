# Regular Expressions in PicoRuby.wasm

PicoRuby.wasm uses the picoruby-regexp gem for `Regexp` and `MatchData`.
The microcontroller builds use the same gem. Thus a pattern gives the same result in the browser and on the device.

The reference for the syntax, the options and the API is
[picoruby-regexp/README.md](../../picoruby-regexp/README.md).
This page gives only the notes that are specific to PicoRuby.wasm.

## Overview

- The engine is C code in the wasm binary. It does not use the JavaScript `RegExp`.
- Text is UTF-8. `MatchData#begin`, `MatchData#end`, `Regexp#=~` and the `pos` argument count characters.
- A match takes time linear in the subject. A pattern with a backreference is the exception (see the README).
- A match is synchronous. It does not suspend the task.

## Basic Usage

```ruby
re = /(\w+)\s(\w+)/i
md = re.match("Hello World")
md[0]        #=> "Hello World"
md.captures  #=> ["Hello", "World"]

"k=v" =~ /(?<key>\w+)=(?<val>\w+)/
$~[:key]     #=> "k"
$2           #=> "v"

"a1b2".scan(/\d/)          #=> ["1", "2"]
"a, b,c".split(/,\s*/)     #=> ["a", "b", "c"]
"<b>".gsub("<", "&lt;")    #=> "&lt;b>"
```

## Changes from the JavaScript RegExp version

Earlier releases of PicoRuby.wasm wrapped the JavaScript `RegExp`.
The table shows the changes that can affect existing code.

| Item                            | JavaScript RegExp version            | picoruby-regexp                                     |
|---------------------------------|--------------------------------------|-----------------------------------------------------|
| `\A`, `\z`, `\h`, `[[:alpha:]]` | Error                                | Supported                                           |
| `x` flag                        | Accepted, no effect                  | Whitespace and comments are not part of the pattern |
| `$~`, `$1` to `$9`              | Not set                              | Set, as in CRuby                                    |
| Named captures in `MatchData`   | Not available                        | `md[:name]`, `names`, `named_captures`              |
| `String#scan`                   | Not available                        | Supported                                           |
| `String#split` with a Regexp    | Not available                        | Supported                                           |
| `\p{...}`                       | ECMAScript names (`\p{sc=Hiragana}`) | POSIX class names only (`\p{Alpha}`), ASCII         |
| `i` flag                        | Unicode case folding                 | ASCII letters only                                  |
| Lookbehind body                 | Any length                           | Bounded length only                                 |

To match a script, use a range of code points.
For example, write `[ぁ-ん]` for Hiragana in place of `\p{sc=Hiragana}`.

## Performance

These numbers come from a production build in Chrome.
They compare the picoruby-regexp build with the JavaScript RegExp build.

- A match with a Regexp takes 1.4 to 2 times longer. V8 compiles a JavaScript `RegExp` to machine code.
- A `gsub` with a Regexp over a long text is about 3 times faster.
- A `sub` or `gsub` with a String pattern and a String replacement does not make a Regexp.
  The gem searches the bytes directly. Over a long text, this is about 3.6 times faster.
- The wasm binary is about 39 KB larger (15 KB after Brotli).

## See Also

- [picoruby-regexp/README.md](../../picoruby-regexp/README.md) -- Syntax, options, API and differences from CRuby
- [architecture.md](architecture.md) -- Task-based execution model
- [interoperability_between_js_and_ruby.md](interoperability_between_js_and_ruby.md) -- JS/Ruby type conversion
