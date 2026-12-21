#
# The runner is a CRuby script. RUBY is the VM that runs the tests.
#
# Usage: RUBY=path/to/picoruby ruby -I path/to/picoruby-picotest/mrblib path/to/runner.rb
#

require 'picotest'

dir = File.dirname(File.expand_path(__FILE__))
exit 1 if 0 < Picotest::Runner.new(dir).run
