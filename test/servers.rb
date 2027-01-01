# frozen_string_literal: true

require "net/http"
require "socket"
require "timeout"

def check_server(name)
  port = TCPServer.open("127.0.0.1", 0) { |server| server.addr[1] }
  origin = "http://127.0.0.1:#{port}"
  args = case name
  when "puma" then ["-b", "tcp://127.0.0.1:#{port}", "test/config.ru"]
  when "falcon" then ["serve", "-n", "1", "-b", origin, "-c", "test/config.ru"]
  end
  pid = spawn({ "SERVER_TEST" => "1" }, name, *args, pgroup: true)
  Timeout.timeout(20) do
    begin
      response = Net::HTTP.get_response(URI("#{origin}/echo"))
    rescue Errno::ECONNREFUSED
      sleep 0.1
      retry
    end
    raise response.inspect unless response.code == "200"
  end
  %w[/echo?x=%00 /%c0 /.git/config /nested/index.PHP /wp-admin /a/%2e%2e].each do |path|
    response = Net::HTTP.get_response(URI(origin + path))
    raise "#{path}: #{response.inspect}" unless response.code == "404" && response.body == "Not found"
  end
  response = Net::HTTP.post(URI("#{origin}/media/direct_uploads"), "{}", "Content-Type" => "application/json")
  raise response.inspect unless response.code == "404" && response.body == "Not found"
  puts "#{name} passed"
ensure
  if pid
    Process.kill("TERM", -pid)
    Process.wait(pid)
  end
end

%w[puma falcon].each { |name| check_server(name) }
