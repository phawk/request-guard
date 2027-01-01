# frozen_string_literal: true

ENV["UNMOUNTED"] = "1"
require_relative "test/application"
require "benchmark"

def measure(label, app, path, status, count = 10_000)
  template = Rack::MockRequest.env_for(path)
  request = lambda do
    code, _, body = app.call(template.dup)
    raise "unexpected status #{code}" unless code == status
    body.each { |_| }
    body.close if body.respond_to?(:close)
  end
  50.times { request.call }
  GC.start
  before = GC.stat(:total_allocated_objects)
  elapsed = Benchmark.realtime { count.times { request.call } }
  objects = GC.stat(:total_allocated_objects) - before
  printf "%-26s %9.2f µs %8.1f objects/request\n", label, elapsed * 1e6 / count, objects.fdiv(count)
end

puts "Ruby #{RUBY_VERSION}, Rack #{Rack.release}, Rails #{Rails.version}"
response = [200, {}, ["ok"]]
rack = ->(_) { response }
guard = RequestGuard.new(rack)
measure("bare Rack", rack, "/store", 200)
measure("clean", guard, "/store", 200)
measure("blocked", guard, "/wp-admin", 404)
measure("Rails 404", TestApp, "/wp-admin", 404, 500)
[1024, 4096, 16384].each do |size|
  path = "/" + "a" * (size - 1)
  measure("bare #{size} bytes", rack, path, 200, 2000)
  measure("Rails 404 #{size} bytes", TestApp, path, 404, 200)
  measure("clean #{size} bytes", guard, path, 200, 2000)
  measure("blocked #{size} bytes", guard, "/" + "a" * (size - 5) + ".php", 404, 2000)
  measure("encoded #{size} bytes", guard, "/" + "%61" * ((size - 1) / 3), 200, 100)
end
policy = ->(request, _) { !request.session[:user_id] }
measure("storage :all", RequestGuard.new(TestApp, block_active_storage: :all), "/media/disk/key/file", 404, 500)
measure("storage session check", RequestGuard.new(TestApp, block_active_storage: policy), "/media/disk/key/file", 404, 500)
