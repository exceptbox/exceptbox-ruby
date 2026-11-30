# frozen_string_literal: true

source "https://rubygems.org"

gemspec

group :development, :test do
  gem "rake"
  gem "minitest"
  gem "rack"
  gem "rails", ENV.fetch("RAILS_VERSION", ">= 7.1") # integration tests only; not a runtime dependency
end
