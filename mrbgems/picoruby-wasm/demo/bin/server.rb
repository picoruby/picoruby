#!/usr/bin/env ruby
require 'bundler/inline'

gemfile do
  source 'https://rubygems.org'
  gem 'webrick'
end

variant = ENV.fetch("WASM_BUILD", "debug")

ROOT = File.expand_path('../../www', __FILE__)
DIST = File.expand_path("../../../npm/picoruby/#{variant}", __FILE__)

server = WEBrick::HTTPServer.new(
  Port: 8080,
  DocumentRoot: ROOT,
  ConfigureBlock: -> (server) {
    server[:HTTPHeader] = { 
      'Cache-Control' => 'no-store, no-cache, must-revalidate',
      'Pragma' => 'no-cache',
      'Expires' => '0'
    }
  }
)

server.config[:MimeTypes]['wasm'] = 'application/wasm'

js_filename = "picoruby.js"
wasm_filename = "picoruby.wasm"
wasm_map_filename = "picoruby.wasm.map"

ROUTES = {
  "/#{js_filename}" => [js_filename, 'application/javascript', DIST],
  '/init.iife.js' => ['init.iife.js', 'application/javascript', DIST],
  "/#{wasm_filename}" => [wasm_filename, 'application/wasm', DIST],
  "/#{wasm_map_filename}" => [wasm_map_filename, 'application/json', DIST],
  # The gems of IRB that binding.irb of the debug build fetches
  # (`rake wasm:irb_gems` makes the file)
  '/irb-gems.json' => ['irb-gems.json', 'application/json', DIST]
}

ROUTES.each do |path, (filename, content_type, dir)|
  server.mount_proc(path) do |req, res|
    res.body = File.read(File.join(dir, filename))
    res['Content-Type'] = content_type
    res['Cache-Control'] = 'no-store, no-cache, must-revalidate'
    res['Pragma'] = 'no-cache'
    res['Expires'] = '0'
  end
end

puts "Starting server for picoruby on http://localhost:8080"
puts "Available routes:"
ROUTES.keys.each { |path| puts "  http://localhost:8080#{path}" }

trap('INT') { server.shutdown }
server.start
