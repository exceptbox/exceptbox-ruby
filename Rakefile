# frozen_string_literal: true

require "bundler/gem_tasks"
require "rake/testtask"

# Two separate processes: the unit tests must pass without Rails loaded,
# which is how the gem runs in plain Ruby, Sinatra or Hanami apps.
namespace :test do
  Rake::TestTask.new(:unit) do |t|
    t.libs << "test" << "lib"
    t.test_files = FileList["test/unit/**/*_test.rb"]
    t.warning = false
  end

  Rake::TestTask.new(:rails) do |t|
    t.libs << "test" << "lib"
    t.test_files = FileList["test/rails/**/*_test.rb"]
    t.warning = false
  end
end

desc "Run unit and Rails tests"
task test: %w[test:unit test:rails]
task default: :test
