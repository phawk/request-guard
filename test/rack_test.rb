# frozen_string_literal: true

require "json"
require "minitest/autorun"
require "rack/mock"
require "rack/lint"
require "rack-request-guard"

class GuardTest < Minitest::Test
  def setup
    @calls = 0
    @response = [200, { "content-type" => "text/plain" }, ["ok"]]
    @app = ->(env) { @calls += 1; @response }
    @guard = RequestGuard.new(@app)
  end

  def env(url, method = "GET")
    path, _, query = url.partition("?")
    { "PATH_INFO" => path.freeze, "QUERY_STRING" => query.freeze, "REQUEST_METHOD" => method }
  end

  def test_blocking_examples_and_event_privacy
    hits = []
    subscriber = ->(*args) { hits << args.last }
    ActiveSupport::Notifications.subscribed(subscriber, "match.request_guard") do
      {
        nul_byte: ["/a\0b", "/a%00", "/?%00key=secret", "/?x=\0", "/?key=%00"],
        invalid_path_encoding: ["/%c0", "/\xff", "/%ED%A0%80"],
        exposed_files: ["/.git", "/.GIT/config", "/%2eenv", "/.env.local"],
        php: ["/xmlrpc.php", "/nested/index.PHP", "/assets/a%2ephp"],
        wordpress: ["/wp-admin", "/WP-content/a.css", "/wp-includes%2fx"],
        parent_segment: ["/..", "/files/%2e%2E/a", "/a%2f../b"]
      }.each do |rule, urls|
        urls.each do |url|
          assert_equal 404, @guard.call(env(url, "PATCH")).first, url.inspect
          assert_equal [{ rule: rule, action: :block, method: "PATCH" }], hits.shift(hits.length)
        end
      end
    end
    assert_equal 0, @calls
  end

  def test_pass_through_without_rewriting_or_reading
    input = Object.new
    def input.read(*) = raise("unexpected body read")
    urls = %w[/a%2500 /?a=%2500 /caf%C3%A9 /files/%25c0.txt /.well-known/oauth-authorization-server
              /.environment /.github /.env.local/file /nested/.git /learn/php /guide.php.pdf /?next=/index.php
              /wp-sample /wp-admin-tools /files/..txt /v1..2 /?q=.. /%252e%252e /?x=%c0]
    urls.each do |url|
      request = env(url, "POST").merge("rack.input" => input).freeze
      assert_same @response, @guard.call(request), url
    end
    assert_equal urls.size, @calls
    assert_equal 404, @guard.call(env("/.git").merge("rack.input" => input)).first
  end

  def test_rack_contract
    client = Rack::MockRequest.new(Rack::Lint.new(@guard))
    %w[GET HEAD POST PUT DELETE OPTIONS].each do |method|
      response = client.request(method, "/index.php")
      assert_equal 404, response.status
      assert_equal "text/plain; charset=utf-8", response["content-type"]
      assert_equal "no-store", response["cache-control"]
      assert_equal method == "HEAD" ? "" : "Not found", response.body
    end
  end

  def test_custom_response_only_for_blocking_matches
    guard = RequestGuard.new(@app, rules: { php: :report }) do |env, rule|
      next unless env["PATH_INFO"].start_with?("/wp-admin/")

      [403, { "content-type" => "application/json", "x-rule" => rule.to_s }, [JSON.generate(method: env["REQUEST_METHOD"])]]
    end
    client = Rack::MockRequest.new(Rack::Lint.new(guard))
    assert_equal 200, client.get("/index.php").status
    assert_equal "Not found", client.get("/.git").body
    %w[GET HEAD].each do |method|
      response = client.request(method, "/wp-admin/index.php")
      assert_equal 403, response.status
      assert_equal "application/json", response["content-type"]
      assert_equal "wordpress", response["x-rule"]
      assert_equal method == "HEAD" ? "" : '{"method":"GET"}', response.body
    end
  end

  def test_per_instance_rules_stop_only_at_first_block
    hits = []
    subscriber = ->(event) { hits << event.payload.values_at(:rule, :action) }
    url = "/wp-admin/../a.php"
    ActiveSupport::Notifications.subscribed(subscriber, "match.request_guard") do
      guard = RequestGuard.new(@app, rules: { php: :report })
      assert_equal 404, guard.call(env(url)).first
      assert_equal [[:php, :report], [:wordpress, :block]], hits
      hits.clear
      report = RequestGuard.new(@app, mode: :report, rules: { wordpress: :off, php: :block })
      assert_same @response, report.call(env(url))
      assert_equal [[:php, :report], [:parent_segment, :report]], hits
      assert_equal 404, @guard.call(env(url)).first
      assert_equal [:php, :block], hits.last
    end
  end

  def test_exceptions_are_rule_and_segment_specific
    guard = RequestGuard.new(@app, except: { nul_byte: { subtree: ["/api/v1/plans"], exact: ["/a+b"] } })
    %w[/api/v1/plans /API/v1/plans/%00 /a+b /a%2Bb].each do |path|
      assert_same @response, guard.call(env("#{path}?x=%00"))
    end
    %w[/api/v1/plans2 /api/v1/plans/a.php /a+b/c /a%20b].each do |path|
      assert_equal 404, guard.call(env("#{path}?x=%00")).first
    end
  end

  def test_invalid_configuration_fails_at_construction
    [{ unknown: true }, { mode: :off }, { rules: { typo: :off } }, { rules: { php: true } },
     { except: { typo: {} } }, { except: { php: { prefix: [] } } }, { except: { php: { exact: ["x"] } } },
     { block_active_storage: true }, { authenticate_active_storage: true }].each do |options|
      assert_raises(ArgumentError) { RequestGuard.new(@app, **options) }
    end
  end
end
