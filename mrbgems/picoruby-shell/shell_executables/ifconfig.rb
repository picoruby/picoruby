# ifconfig - display network interface configuration

begin
  require 'openthread'
  thread = true
rescue LoadError
  thread = false
end

if thread
  puts "Link: Thread"
  puts "  Role: #{OpenThread.role}"
  if OpenThread.attached?
    puts "  Status: UP"
    puts "  Mesh-local EID: #{OpenThread.eid || 'unassigned'}"
    addresses = OpenThread.addresses
    if addresses.empty?
      puts "  Addresses: none"
    else
      puts "  Addresses:"
      i = 0
      addresses_size = addresses.size
      while i < addresses_size
        puts "    #{addresses[i]}"
        i += 1
      end
    end
  else
    puts "  Status: DOWN"
  end
  return
end

begin
  require 'network'
rescue LoadError
  puts "Network interface not available"
  return
end

unless Network::WiFi.initialized?
  puts "Network::WiFi not initialized"
  return
end

puts "Link: WiFi"

if Network::WiFi.link_connected?
  puts "  Status: UP (#{Network::WiFi.tcpip_link_status_name})"
  if Network::WiFi.dhcp_supplied?
    puts "  DHCP: Active"
    puts "  IP Address: #{Network::WiFi.ipv4_address || 'unassigned'}"
    puts "  Netmask:    #{Network::WiFi.ipv4_netmask || 'unassigned'}"
    puts "  Gateway:    #{Network::WiFi.ipv4_gateway || 'unassigned'}"
  else
    puts "  DHCP: Inactive"
  end
else
  puts "  Status: DOWN"
end
