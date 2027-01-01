# frozen_string_literal: true

require_relative "application"
require "minitest/autorun"
require "rack/test"

class RailsBoundaryTest < Minitest::Test
  def test_stack_and_static_files
    stack = TestApp.middleware.map(&:klass)
    assert_equal stack.index(ActionDispatch::Executor) - 1, stack.index(RequestGuard)
    client = Rack::MockRequest.new(TestApp)
    if ENV["STATIC"] == "on"
      assert_operator stack.index(ActionDispatch::Static), :<, stack.index(RequestGuard)
      assert_equal "static fixture\n", client.get("/served.php").body
    else
      refute_includes stack, ActionDispatch::Static
      assert_equal "Not found", client.get("/served.php").body
    end
    assert_equal "Not found", client.get("/assets/missing.php").body
  end

  def test_rejections_do_not_route_run_controllers_or_query
    unexpected = []
    listener = ->(event) { unexpected << event.name }
    ActiveSupport::Notifications.subscribed(listener, /sql.active_record|start_processing.action_controller/) do
      %w[/echo?x=%00 /%c0 /.git/config /index.php /wp-admin /a/%2e%2e].each do |path|
        env = Rack::MockRequest.env_for(path)
        status, _, body = TestApp.call(env)
        assert_equal 404, status
        assert_equal ["Not found"], body
        refute env["test.routed"]
      end
    end
    assert_empty unexpected
    env = Rack::MockRequest.env_for("/missing")
    TestApp.call(env).last.close
    assert env["test.routed"]
  end

  def test_webhook_and_multipart_bytes_survive
    client = Rack::Test::Session.new(Rack::MockSession.new(TestApp))
    data = "receipt\0%00\xff".b
    signature = OpenSSL::HMAC.hexdigest("SHA256", "secret", data)
    client.post("/echo", data, "CONTENT_TYPE" => "application/octet-stream", "HTTP_SIGNATURE" => signature)
    assert_equal signature, OpenSSL::HMAC.hexdigest("SHA256", "secret", client.last_response.body)
    file = Rack::Test::UploadedFile.new(StringIO.new(data), "application/octet-stream", true, original_filename: "a.bin")
    client.post("/echo", file: file)
    assert_equal data, client.last_response.body.b
  end
end
