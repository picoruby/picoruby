# picoirb: IRB of CRuby on PicoRuby. picoirb.c defines ARGV and $0
# before this runs. PicoIRB.setup (mrblib/picoirb.rb) puts the gems of
# IRB on $LOAD_PATH.

begin
  PicoIRB.setup
rescue LoadError => e
  lines = e.message.split("\n")
  i = 0
  n = lines.size
  while i < n
    $stderr.puts "picoirb: #{lines[i]}"
    i += 1
  end
  exit 1
end
require "irb"
# the path CRuby's exe/irb gives: IRB shows its banner for it, and sets
# $0 to "irb". IRB comes from the gem: there is no RBS of it here.
IRB.start(File.join(Gem.loaded_specs["irb"].gem_dir, "exe", "irb")) # steep:ignore
