# Request Guard

Reject malformed URLs and common scanner probes before Rails logs, parses or routes them. Request Guard checks every HTTP method without reading request bodies, maintaining IP lists or calling external services. Keep your proxy rules: requests rejected there never cost Ruby a worker.

## Mount once

Add `gem "rack-request-guard", "~> 0.2.0"` to your Gemfile and run `bundle install`. In your application class in `config/application.rb`:

```ruby
config.middleware.insert_before ActionDispatch::Executor, RequestGuard
```

Requiring the gem alone filters nothing. This mount leaves outer middleware in place. When enabled, `ActionDispatch::Static` serves existing files first. Missing assets still reach the guard. Keep secrets out of public directories.

The first blocking match returns a non-cacheable 404 (`Cache-Control: no-store`, `text/plain; charset=utf-8`, body `Not found`, empty for HEAD). Otherwise the app receives the original URL and body. The guard scans a private copy of `PATH_INFO`, percent-decoded once with literal `+` and ASCII case folding. It doesn't normalize repeated or trailing slashes. It scans raw `QUERY_STRING` only for NUL.

| Rule, in order | Blocks | Passes this rule |
| --- | --- | --- |
| `nul_byte` | Literal NUL or `%00` in path or query, even in a key | `%2500`, binary uploads |
| `invalid_path_encoding` | Invalid UTF-8 such as `/%c0` | `/caf%C3%A9`, `/files/%25c0.txt` |
| `exposed_files` | Root `/.git` and descendants, `/.env` and `/.env.*` files | `/.github`, `/.environment`, `/.well-known/…` |
| `php` | Paths ending in `.php`, including `/nested/index.PHP` | `/guide.php.pdf`, `/?next=/index.php` |
| `wordpress` | Root `/wp-admin`, `/wp-content`, `/wp-includes` and descendants | `/wp-sample`, `/wp-admin-tools` |
| `parent_segment` | Whole `..` segments, including `/%2e%2e/` | `/v1..2`, `/..txt`, `/?q=..` |

These checks reduce avoidable work. They don't validate application input, prevent injection or replace authorization, rate limits or request size limits.

## Customize the same mount

Replace the default line rather than adding another guard. This example preserves an API's own malformed-slug response, reports PHP matches and leaves WordPress alone:

```ruby
config.middleware.insert_before ActionDispatch::Executor, RequestGuard,
  rules: { wordpress: :off, php: :report },
  except: { nul_byte: { exact: ["/legacy"], subtree: ["/api/v1/plans"] } }
```

Each rule defaults to `:block`. A `:report` match still lets later rules block. Set `mode: :report` on the mount to observe **all enabled rules**, including storage, without blocking. Disabled rules stay off. Invalid rule names and options raise at startup.

Use decoded absolute paths without query strings. `subtree` includes the root and its descendants, never a sibling like `/api/v1/plans2`. Each exception affects only its named rule. Keep validation in the endpoint you exempt.

## Return a custom Rack response

Pass a block to the mount to handle the first blocking URL rule. It receives the original Rack environment and rule symbol. Return a Rack triple with your own headers, or `nil` for the default 404. For example, to return JSON without exempting malformed API paths:

```ruby
config.middleware.insert_before ActionDispatch::Executor, RequestGuard do |env, rule|
  path = env.fetch("PATH_INFO").b
  next unless path == "/api" || path.start_with?("/api/")

  plan = rule == :nul_byte && path.start_with?("/api/v1/plans/")
  body = JSON.generate(error: plan ? "Plan not found" : "Not found")
  [404, { "content-type" => "application/json", "cache-control" => "no-store" }, [body]]
end
```

HEAD keeps the status and headers but closes and discards the body. Reports, exceptions and Active Storage controller denials don't invoke this block. It runs before Rails routing, so avoid parsing untrusted parameters.

## Optional Active Storage policy

Storage access stays unchanged by default (`block_active_storage: false`). Set `:all` to deny built-in reads and writes, or `:writes` to deny direct upload creation and disk updates while keeping disk downloads, blobs and representations public. Proxy and redirect actions are both reads. The six URL rules still apply to these paths.

For example, with Warden, block only signed-out writes:

```ruby
config.middleware.insert_before ActionDispatch::Executor, RequestGuard,
  block_active_storage: ->(request, operation) {
    operation == :write && !request.env.fetch("warden").authenticated?(:user)
  }
```

A truthy result denies access. Remove `operation == :write &&` to require sign-in for reads too. The guard passes the policy and mode through `request_guard.active_storage` only when configured. Its Rails callback runs after session and authentication middleware, before blob lookup or processing. It uses the routed action, so custom prefixes and method overrides work. Errors propagate. Active Storage doesn't inherit your `ApplicationController`; don't assume `current_user` exists.

**Report mode allows real writes.** Keep existing controls during evaluation. Sign-in alone doesn't authorize access to a specific record. This policy doesn't cover custom controllers, cached responses or previously issued cloud URLs. It leaves server-side attachment APIs and URL generation intact.

### Reuse controller authentication

If your `Authentication` concern already saves the return path and redirects guests in `require_authentication`, remove the Active Storage authentication and caching initializer. Use this single mount in `config/application.rb`:

```ruby
config.middleware.insert_before ActionDispatch::Executor, RequestGuard,
  authenticate_active_storage: -> {
    extend ::Authentication
    require_authentication
  }
```

The callback runs on each built-in storage controller instance before lookup, variant processing or proxy session suppression. `extend` supplies instance methods without installing the concern's `included` callbacks. Redirect, render or call `head` to stop the action. Return values are ignored. If configured, `block_active_storage` still runs after successful authentication.

This option sets `Cache-Control: no-store` on allowed reads and writes too, including redirects and proxies before streaming. **Report mode skips the authentication callback and its cache changes** because running it could redirect or modify the session. Existing policy predicates still report matches.

## Count matches locally

There is no default hit log. Subscribe to `match.request_guard` to count by rule, including `:active_storage`. The payload contains only `rule`, `action` (`:block` or `:report`) and `method`. For example, with an app-provided metrics client:

```ruby
ActiveSupport::Notifications.subscribe("match.request_guard") do |event|
  hit = event.payload
  metrics.increment("request_guard.#{hit[:rule]}.#{hit[:action]}")
end
```

Subscribers run synchronously. Keep them cheap. A request can produce multiple reports before the first block. See [release notes](CHANGELOG.md) for changes to the defaults.

## Release a version

Update the gemspec version, installation example and changelog in one PR. After both Rack jobs pass on `main`, CI tags the tested commit and starts **Publish to RubyGems** only if the gem version increased. If publishing fails after tagging, rerun that workflow on the existing tag after checking RubyGems. Never move a release tag.

## Reproduce the checks

With Ruby 4.1.0 (pinned in `.ruby-version`), Bundler and SQLite, run the following from the checkout. `bin/test` boots separate Rails processes for each middleware configuration and starts temporary loopback Puma and Falcon servers.

```sh
for version in '~> 2.2' '~> 3.0'; do
  export RACK_VERSION="$version"
  bundle install && bin/test && bundle exec ruby benchmark.rb || exit 1
done
```

### Sample costs per request

Ruby 4.1.0, Rails 8.0.5.2, Linux x86-64. Each cell shows **mean µs / allocated Ruby objects** from one warmed run. Includes copying a prepared Rack environment and consuming the response. No network or metrics subscriber. The guard wraps a constant Rack response for URL measurements. Rails 404s run the unguarded test stack. Storage rows include Rails and a denied disk download, with a simple session lookup rather than a real identity provider.

| Scenario | Rack 2.2.26 | Rack 3.2.9 |
| --- | ---: | ---: |
| Bare Rack | 0.43 / 1 | 0.51 / 1 |
| Clean `/store` | 1.07 / 2 | 1.32 / 2 |
| Block `/wp-admin` | 1.80 / 7 | 1.93 / 7 |
| Rails 404 `/wp-admin` | 517 / 635 | 481 / 614 |
| Clean 1 / 4 / 16 KiB | 3.0, 8.5, 25.5 / 2 | 3.1, 8.8, 32.8 / 2 |
| Block `.php` 1 / 4 / 16 KiB | 1.9, 3.1, 10.8 / 7 | 1.9, 3.1, 9.0 / 7 |
| Percent-encoded 1 / 4 / 16 KiB | 6.9, 20.2, 56.6 / 3 | 6.0, 19.8, 69.2 / 3 |
| Rails 404 16 KiB | 1,143 / 651 | 1,377 / 630 |
| Storage `:all` | 485 / 706 | 637 / 664 |
| Storage session predicate | 658 / 757 | 590 / 716 |

Long-path timings are consistent with linear scans; allocation counts stayed flat as inputs grew. The integration tests observed no SQL, route constraint or controller execution on early blocks. Measure your own predicates and production stack separately.
