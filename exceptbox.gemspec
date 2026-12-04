# frozen_string_literal: true

require_relative "lib/exceptbox/version"

Gem::Specification.new do |spec|
  spec.name    = "exceptbox"
  spec.version = Exceptbox::VERSION
  spec.authors = ["Inzamam Tahir"]

  spec.summary     = "Free error monitoring for Ruby on Rails. One gem, zero dependencies."
  spec.description = "Exceptbox reports exceptions from Rails requests, ActiveJob and Sidekiq jobs, rake tasks " \
                     "and Rails.error with no code changes, with stack traces, request details, users and " \
                     "breadcrumbs. Passwords, tokens and filter_parameters are scrubbed inside your app before " \
                     "sending. No runtime dependencies."
  spec.homepage = "https://exceptbox.com"
  spec.license  = "MIT"
  spec.required_ruby_version = ">= 3.1"

  spec.metadata = {
    "homepage_uri"          => spec.homepage,
    "source_code_uri"       => "https://github.com/exceptbox/exceptbox-ruby",
    "changelog_uri"         => "https://github.com/exceptbox/exceptbox-ruby/blob/main/CHANGELOG.md",
    "bug_tracker_uri"       => "https://github.com/exceptbox/exceptbox-ruby/issues"
  }

  spec.files = Dir["lib/**/*", "README.md", "LICENSE.txt", "CHANGELOG.md"]
  spec.require_paths = ["lib"]
end
