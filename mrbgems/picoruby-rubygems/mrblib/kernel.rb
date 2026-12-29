# Kernel#gem(name, *requirements): true when the gem is loaded (Gem.setup
# put it on the load path) at a version the requirements take;
# Gem::MissingSpecError otherwise, as RubyGems raises
module Kernel
  private

  def gem(name, *requirements)
    Gem::Specification.find_by_name(name, *requirements)
    true
  end
end
