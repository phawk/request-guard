# frozen_string_literal: true

ENV["UNMOUNTED"] = "1"
require_relative "application"
require "minitest/autorun"
require "rack/test"

class StorageTest < Minitest::Test
  module Authentication
    private

    def require_authentication
      return if session[:signed_in]

      session[:return_to] = request.fullpath
      redirect_to "/login"
    end
  end

  def test_controller_authentication_precedes_lookup_and_keeps_storage_private
    guard = RequestGuard.new(TestApp, authenticate_active_storage: -> {
      extend Authentication
      require_authentication
    })
    browser = Rack::Test::Session.new(Rack::MockSession.new(guard))
    %w[blobs/redirect blobs/proxy representations/redirect representations/proxy disk].each do |route|
      assert_equal "http://example.org/login", browser.get("/media/#{route}/invalid/invalid/file").location
    end
    assert_equal 302, browser.post("/media/direct_uploads").status
    assert_equal 302, browser.put("/media/disk/invalid").status

    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("abc"), filename: "receipt.txt")
    proxy = TestApp.routes.url_helpers.rails_storage_proxy_path(blob) + "?download=1"
    assert_equal 302, browser.get(proxy).status
    assert_equal "http://example.org#{proxy}", browser.post("/login").location
    assert_equal "abc", browser.follow_redirect!.body
    assert_equal "no-store", browser.last_response["cache-control"]
    assert browser.last_response["last-modified"], "Rack 2 needs a validator to avoid buffering the stream"
    assert_empty browser.head(proxy).body
    assert_equal "no-store", browser.last_response["cache-control"]
    assert_equal 302, browser.get(TestApp.routes.url_helpers.rails_blob_path(blob)).status
    assert_equal "no-store", browser.last_response["cache-control"]
    assert_equal "abc", browser.follow_redirect!.body
    assert_equal "no-store", browser.last_response["cache-control"]
    assert_includes client.get(proxy)["cache-control"], "public"
  ensure
    blob&.purge
  end

  def client(policy = false, **options)
    app = RequestGuard.new(TestApp, block_active_storage: policy, **options)
    Rack::MockRequest.new(app)
  end

  def upload(client, headers = {})
    input = { blob: { filename: "receipt.png", byte_size: 3, checksum: Digest::MD5.base64digest("abc"), content_type: "image/png" } }
    client.post("/media/direct_uploads", headers.merge("CONTENT_TYPE" => "application/json", input: input.to_json))
  end

  def test_disabled_and_report_allow_real_writes
    before = ActiveStorage::Blob.count
    assert_equal 200, upload(Rack::MockRequest.new(TestApp)).status
    assert_equal 200, upload(client).status
    hits = []
    ActiveSupport::Notifications.subscribed(->(event) { hits << event.payload }, "match.request_guard") do
      report = client(:all, mode: :report, authenticate_active_storage: -> { raise "unexpected auth" })
      assert_equal 200, upload(report).status
    end
    assert_equal before + 3, ActiveStorage::Blob.count
    assert_equal [{ rule: :active_storage, action: :report, method: "POST" }], hits
  end

  def test_writes_denied_including_method_override
    before = ActiveStorage::Blob.count
    assert_denied upload(client(:writes))
    assert_equal before, ActiveStorage::Blob.count

    url = JSON.parse(upload(client).body).dig("direct_upload", "url")
    blob = ActiveStorage::Blob.order(:id).last
    assert_denied client(:writes).put(url, input: "abc", "CONTENT_TYPE" => "image/png")
    assert_denied client(:writes).post(url, "HTTP_X_HTTP_METHOD_OVERRIDE" => "PUT")
    refute blob.service.exist?(blob.key)
    assert_equal 204, client.put(url, input: "abc", "CONTENT_TYPE" => "image/png").status
  ensure
    blob&.purge
  end

  def test_signed_out_predicate_sees_session_and_only_runs_for_storage
    calls = []
    policy = ->(request, operation) {
      calls << operation
      assert request.session.enabled?
      operation == :write && !request.env["test.signed_in"]
    }
    guarded = client(policy)
    assert_equal 200, guarded.get("/echo").status
    assert_denied upload(guarded)
    assert_equal 200, upload(guarded, "test.signed_in" => true).status
    guarded.get("/media/disk/invalid/file")
    assert_equal [:write, :write, :read], calls
    assert_raises(KeyError) { upload(client(->(request, _) { request.env.fetch("warden") })) }
  end

  def test_receipts_and_storage_work
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("abc"), filename: "receipt.png", content_type: "image/png", identify: false)
    redirect = TestApp.routes.url_helpers.rails_blob_path(blob)
    proxy = TestApp.routes.url_helpers.rails_storage_proxy_path(blob)
    response = client(:writes).get(redirect)
    assert_equal 302, response.status
    disk = response["location"]
    assert_equal "abc", client(:writes).get(disk).body
    assert_equal "abc", client(:writes).get(proxy).body

    events = []
    listener = ->(event) { events << event.name }
    ActiveSupport::Notifications.subscribed(listener, /sql.active_record|service_.*active_storage/) do
      assert_denied client(:all).get(redirect)
      assert_denied client(:all).get(proxy)
      assert_denied client(:all).get(disk)
      %w[redirect proxy].each do |action|
        assert_denied client(:all).get("/media/representations/#{action}/#{blob.signed_id}/invalid/receipt.png")
      end
    end
    assert_empty events
  ensure
    blob&.purge
  end

  def assert_denied(response)
    assert_equal 404, response.status
    assert_equal "Not found", response.body
    assert_equal "no-store", response["cache-control"]
    assert_equal "text/plain; charset=utf-8", response["content-type"]
  end
end
