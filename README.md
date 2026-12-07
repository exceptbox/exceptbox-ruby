# Exceptbox for Ruby

**Free error monitoring for Ruby on Rails. One gem, zero dependencies,
5,000 events a month free.**

Exceptbox reports exceptions from your app to [Exceptbox](https://exceptbox.com),
with the stack trace, the code around it, the request, the user and the steps
that led up to it. Errors are grouped by root cause, and you're alerted by
email or Slack.

- **Rails**: requests, ActiveJob, `Rails.error`, rake tasks and `rails runner`
- **Sidekiq** jobs
- **Rack** apps (Sinatra, Hanami, Roda...)
- **Plain Ruby** scripts
- No runtime dependencies. Never slows down or breaks your app: errors are
  sent in batches on a background thread, and Exceptbox never raises.
- Passwords, tokens, card numbers and your `filter_parameters` are removed
  inside your app, before anything is sent.

Works with Ruby 3.1+ and Rails 7.1+ (Rails 8 needs Ruby 3.2+).

## Installation

```ruby
# Gemfile
gem "exceptbox"
```

```bash
bundle install
bin/rails generate exceptbox:install YOUR_API_KEY
bin/rails exceptbox:test        # sends a test error to check the setup
```

Your API key is in your project's settings in the Exceptbox dashboard. Keep
it out of git: set `EXCEPTBOX_API_KEY` in your environment.

That's it. Unhandled exceptions are now reported from production and staging.

## Why Exceptbox

Exceptbox is built only for Ruby and Rails, so setup is one generator and
every error from requests, jobs and scripts arrives grouped by root cause,
with Slack and email alerts. There are no dependencies to add and no per-seat
pricing: the free plan includes unlimited projects and team members, 5,000
events a month and 30 days of history.

## Reporting errors yourself

```ruby
begin
  PaymentGateway.charge(order)
rescue PaymentGateway::Error => e
  Exceptbox.notify(e)                     # sent as a handled "warning"
end

Exceptbox.notify("Stock count went negative")   # a message works too

Exceptbox.notify(e, severity: "info") do |event|
  event.add_metadata(:order, id: order.id, total: order.total)
  event.grouping_hash = "payment-gateway-timeout"  # group these together
end
```

`Rails.error.handle { ... }` and `Rails.error.report(e)` are reported too.

## Adding context

```ruby
class ApplicationController < ActionController::Base
  before_action do
    Exceptbox.set_user(current_user)                      # id, email, name
    Exceptbox.add_metadata(:account, plan: current_account.plan)
  end
end

Exceptbox.leave_breadcrumb("Charged card", { amount: 100 })
```

Controller actions, SQL queries, jobs enqueued and mails sent are recorded as
breadcrumbs automatically.

## Configuration

```ruby
# config/initializers/exceptbox.rb
Exceptbox.configure do |config|
  config.api_key = ENV["EXCEPTBOX_API_KEY"]

  config.enabled_release_stages = %w[production staging]   # default
  config.current_user = ->(env) { env["warden"]&.user }     # Devise
  config.filters += %w[iban national_id]                    # never sent
  config.ignore_classes += %w[MyApp::ExpectedError]
  config.app_version = ENV["GIT_SHA"]                       # auto-detected

  config.before_notify do |event|
    event.ignore! if event.exception.message.include?("Net::ReadTimeout")
  end
end
```

| Setting                                         | Default                                    |                                                                                          |
| ----------------------------------------------- | ------------------------------------------ | ---------------------------------------------------------------------------------------- |
| `api_key`                                     | `ENV["EXCEPTBOX_API_KEY"]`               | Your project's API key                                                                   |
| `endpoint`                                    | `https://api.exceptbox.com`              | `ENV["EXCEPTBOX_ENDPOINT"]`                                                            |
| `release_stage`                               | `Rails.env` / `RACK_ENV`               | `ENV["EXCEPTBOX_RELEASE_STAGE"]`                                                       |
| `enabled_release_stages`                      | `production staging`                     | `nil` sends from every stage                                                           |
| `app_version`                                 | auto                                       | From common hosting env vars, a Capistrano `REVISION` file, or git                     |
| `filters`                                     | passwords, tokens, keys, cookies, cards... | Plus your `filter_parameters`. Strings match any key containing them; Regexps work too |
| `ignore_classes`                              | 404s, bad requests                         | Never reported                                                                           |
| `ignore_request_classes`                      | `ActiveRecord::RecordNotFound`           | Ignored in requests only (a 404 there), reported from jobs                               |
| `send_code`                                   | `true`                                   | Send the lines of code around your frames                                                |
| `breadcrumbs` / `max_breadcrumbs`           | `true` / `25`                          |                                                                                          |
| `capture_handled_errors`                      | `true`                                   | Report `Rails.error.handle`                                                            |
| `report_crashes`                              | `true`                                   | Report the exception that ends a rake task or script                                     |
| `async` / `batch_size` / `max_queue_size` | `true` / `10` / `100`                |                                                                                          |
| `timeout` / `proxy`                         | `5` / `nil`                            |                                                                                          |

## Rack, Sinatra and plain Ruby

```ruby
require "exceptbox"
Exceptbox.configure { |c| c.api_key = ENV["EXCEPTBOX_API_KEY"] }

use Exceptbox::Integrations::Rack          # Rack / Sinatra
Exceptbox::Integrations::AtExit.install!   # report crashes of a script or Rakefile
```

## API

Events are sent to `POST {endpoint}/v1/events`:

```
Exceptbox-Api-Key: <project API key>
Exceptbox-Payload-Version: 1
Content-Type: application/json
Content-Encoding: gzip
```

```jsonc
{
  "payload_version": 1,
  "notifier": { "name": "exceptbox-ruby", "version": "0.1.0", "url": "..." },
  "events": [{
    "exceptions": [{                       // outermost first, then its causes
      "error_class": "NoMethodError",
      "message": "undefined method 'total' for nil",
      "stacktrace": [{
        "file": "app/models/order.rb",     // relative to the project root
        "line": 42,
        "method": "Order#charge",
        "in_project": true,
        "code": { "38": "...", "42": "...", "46": "..." }
      }]
    }],
    "severity": "error",                   // error | warning | info
    "handled": false,
    "source": "request",                   // request, job, sidekiq, process, notify, application...
    "context": "OrdersController#create",
    "grouping_hash": null,                 // optional custom grouping
    "timestamp": "2026-11-29T10:00:00.000Z",
    "app": { "release_stage": "production", "version": "a1b2c3d4e5f6", "type": "rails" },
    "device": { "hostname": "web-1", "runtime_versions": { "ruby": "3.4.5", "rails": "8.1.0" } },
    "user": { "id": 7, "email": "ada@example.com", "name": "Ada Lovelace" },
    "request": { "url": "...", "http_method": "POST", "params": {}, "headers": {},
                 "client_ip": "203.0.113.9", "referer": "...", "request_id": "..." },
    "job": { "class": "InvoiceJob", "id": "...", "queue": "default", "attempt": 1, "arguments": [] },
    "breadcrumbs": [{ "timestamp": "...", "type": "sql", "name": "SELECT ...", "metadata": {}, "duration_ms": 1.2 }],
    "metadata": { "order": { "id": 42 } }
  }]
}
```

Responses: `202` accepted, `401` invalid API key, `413` too large, `429` over
quota or rate limited (the client pauses for `Retry-After` seconds).

## Development

```bash
bundle install
bundle exec rake test        # unit tests (no Rails) + Rails integration tests
```

## License

MIT
