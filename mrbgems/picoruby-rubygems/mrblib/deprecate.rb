# Gem::Deprecate, which a library extends to mark its own methods.
module Gem
  module Deprecate
    def self.skip
      @skip ||= false
    end

    def self.skip=(v)
      @skip = v
    end

    # Yields with the warnings off
    def skip_during
      original = Gem::Deprecate.skip
      Gem::Deprecate.skip = true
      yield
    ensure
      Gem::Deprecate.skip = original
    end
    module_function :skip_during

    # Makes the method `name` warn, on each call, that `repl` (or nothing,
    # for :none) replaces it and that it goes away in that month.
    def deprecate(name, repl, year, month)
      old = "_deprecated_#{name}"
      alias_method old, name
      # a block, as the method needs the arguments above
      define_method(name) do |*args, **opts, &block|
        unless Gem::Deprecate.skip
          target = Module === self ? "#{self}.#{name}" : "#{self.class}##{name}"
          instead = repl == :none ? " with no replacement" : "; use #{repl} instead"
          # this method is a frame of its own only in a build that keeps
          # the lines of the gems
          frames = caller(0, 2)
          at = frames[0].to_s
          at = frames[1].to_s if at.start_with?(__FILE__)
          at = at[/\A.*?:\d+/]
          warn "NOTE: #{target} is deprecated#{instead}. " \
               "It will be removed on or after #{year}-#{month < 10 ? "0" : ""}#{month}." \
               "\n#{target} called from #{at}."
        end
        __send__(old, *args, **opts, &block)
      end
    end
  end
end
