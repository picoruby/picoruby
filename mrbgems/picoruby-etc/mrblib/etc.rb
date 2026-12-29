# The records Etc.getpwuid/getpwnam and Etc.getgrgid/getgrnam answer, with
# the members CRuby's Etc::Passwd and Etc::Group have on every POSIX
# platform. The lookups themselves are in src/etc.c.
module Etc
  Passwd = Struct.new(:name, :passwd, :uid, :gid, :gecos, :dir, :shell)
  Group = Struct.new(:name, :passwd, :gid, :mem)
end
