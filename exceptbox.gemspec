# frozen_string_literal: true

require_relative "lib/exceptbox/version"

Gem::Specification.new do |spec|
  spec.name    = "exceptbox"
  spec.version = Exceptbox::VERSION
  spec.authors = ["Inzamam Tahir"]

  spec.summary     = "Error monitoring for Ruby and Rails apps, reported to Exceptbox."
  spec.description = "Reports exceptions from Rails requests, ActiveJob and Sidekiq jobs, rake tasks and " \
                     "Rails.error to Exceptbox, with stack traces, request details, users and breadcrumbs. " \
                     "No runtime dependencies."
  spec.homepage = "https://exceptbox.com"
  spec.license  = "MIT"
  spec.required_ruby_version = ">= 3.1"

  spec.metadata = {
    "homepage_uri"          => spec.homepage,
    "source_code_uri"       => "https://github.com/exceptbox/exceptbox-ruby",
    "changelog_uri"         => "https://github.com/exceptbox/exceptbox-ruby/blob/main/CHANGELOG.md",
    "bug_tracker_uri"       => "https://github.com/exceptbox/exceptbox-ruby/issues",
    "rubygems_mfa_required" => "true"
  }

  spec.files = Dir["lib/**/*", "README.md", "LICENSE.txt", "CHANGELOG.md"]
  spec.require_paths = ["lib"]
end
