# frozen_string_literal: true

ENV["UNMOUNTED"] = "1"
require_relative "application"
require "minitest/autorun"

class UnmountedTest < Minitest::Test
  def test_requiring_the_gem_alone_does_not_filter
    env = Rack::MockRequest.env_for("/wp-admin")
    TestApp.call(env).last.close
    assert env["test.routed"]
    refute env.key?("request_guard.active_storage")
  end
end
