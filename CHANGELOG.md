# Changelog

## 0.1.7 (2026-12-07)

- Fix: failing rake tasks were not reported. Rake rescues the exception and
  exits, so the crash hook only saw a normal exit. They are now sent, with the
  task name as the context (e.g. `db:migrate:down`, without its arguments).

## 0.1.6 (2026-12-07)

- `ActiveRecord::RecordNotFound` is now reported from web requests too (it was
  ignored there as a 404). To keep ignoring it in requests:
  `config.ignore_request_classes += %w[ActiveRecord::RecordNotFound]`.
- `ActionDispatch::Http::MimeNegotiation::InvalidType` (a malformed `Accept`
  or `Content-Type` header) is no longer ignored by default. To keep ignoring
  it: `config.ignore_classes += %w[ActionDispatch::Http::MimeNegotiation::InvalidType]`.

## 0.1.5 (2026-12-02)

- Reverts the 0.1.4 change: `Exceptbox.notify` again rescues only
  `StandardError`. The code is the same as 0.1.3.

## 0.1.4 (2026-12-02)

- Fix: an error inside Exceptbox that isn't a `StandardError` (a
  `SystemStackError`, `NoMemoryError` or `LoadError`) could escape
  `Exceptbox.notify` and replace the app's own error in requests and jobs, so
  other tools and logs saw Exceptbox's error instead. `notify` now contains
  these too (logged, event dropped) and the original error is always re-raised.

## 0.1.3 (2026-12-02)

- `AbstractController::ActionNotFound` is no longer ignored by default. Rails
  raises it only when a route matches but the controller has no such action
  (e.g. `resources :trucks` routing `PATCH` to a missing `update`), which is a
  bug in the app, not a bad URL (those raise `ActionController::RoutingError`,
  still ignored). To keep ignoring it:
  `config.ignore_classes += %w[AbstractController::ActionNotFound]`.

## 0.1.2 (2026-12-01)

- `ActionController::UnknownFormat` is no longer ignored by default, so
  requests for a format an action can't serve (e.g. `/login.json`) are reported.
  To keep ignoring it: `config.ignore_classes += %w[ActionController::UnknownFormat]`.

## 0.1.1 (2026-12-01)

- Fix: the initializer created by `rails generate exceptbox:install` used
  `ENV.fetch("EXCEPTBOX_API_KEY")`, so apps without the key set (development,
  test, CI, Docker asset builds) failed to boot. It now reads
  `ENV["EXCEPTBOX_API_KEY"]`; without a key the app runs and nothing is sent.
  If you generated the file with 0.1.0, change that line the same way.

## 0.1.0 (2026-12-01)

- First version: Rails, Rack, ActiveJob, Sidekiq, Rails.error and crash
  reporting; breadcrumbs; secret filtering; async batched delivery.
