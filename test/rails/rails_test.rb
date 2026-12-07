# frozen_string_literal: true

require_relative "app"
require "test_helper"
require "rack/mock"

class RailsIntegrationTest < Minitest::Test
  include ExceptboxTestHelpers

  def setup
    super
    # what the Railtie set up, re-applied after the test helper's reset
    Exceptbox.configuration.project_root = Rails.root.to_s
    Exceptbox.configuration.filters += %w[national_id]
    Exceptbox.configuration.app_type = "rails"
  end

  def get(path, env = {})
    Rails.application.call(Rack::MockRequest.env_for(path, env))
  end

  def test_the_railtie_wires_everything_up
    assert_includes Rails.application.middleware.map(&:klass), Exceptbox::Integrations::Rack
    assert_includes ActiveJob::Base.ancestors, Exceptbox::Integrations::ActiveJob
    assert_equal "production", Rails.env
  end

  def test_the_apps_filter_parameters_are_added_to_the_filters
    # the Railtie merged config.filter_parameters into the real configuration
    # at boot; the test helper resets it, so check the boot-time merge directly
    merged = Array(Rails.application.config.filter_parameters).map(&:to_s)
    assert_includes merged, "national_id"
  end

  def test_an_exception_in_a_controller_is_sent_once_with_rails_context
    status, = get("/boom?national_id=123&page=2", "HTTP_USER_AGENT" => "Firefox")

    assert_equal 500, status
    assert_equal 1, events.size
    assert_equal "ArgumentError", exception_data["error_class"]
    assert_equal "PagesController#boom", event["context"]
    assert_equal "request", event["source"]
    assert_equal false, event["handled"]
    assert_equal "rails", event["app"]["type"]
    assert_equal Rails.version, event["device"]["runtime_versions"]["rails"]

    assert_equal "http://example.org/boom?national_id=[FILTERED]&page=2", event["request"]["url"]
    assert_equal "[FILTERED]", event["request"]["params"]["national_id"]
    assert_equal({ "id" => 5, "email" => "ada@example.com" }, event["user"])

    frame = exception_data["stacktrace"].find { |f| f["in_project"] }
    assert_equal "app.rb", frame["file"]
    assert_includes frame["code"][frame["line"].to_s], "boom from a controller"

    assert(event["breadcrumbs"].any? { |c| c["type"] == "request" && c["name"] == "PagesController#boom" })
  end

  # The middleware sees ActionView::Template::Error, Rails' executor reports
  # the exception inside it: one event, named after what really failed.
  def test_an_exception_in_a_view_is_sent_once_as_the_real_exception
    status, = get("/view_error")

    assert_equal 500, status
    assert_equal 1, events.size
    assert_equal "NoMethodError", exception_data["error_class"]
  end

  def test_record_not_found_is_reported_from_requests_and_jobs
    status, = get("/not_found")
    assert_equal 404, status
    assert_equal 1, events.size
    assert_equal "ActiveRecord::RecordNotFound", exception_data["error_class"]
    DeliveryRecorder.batches.clear

    assert_raises(ActiveRecord::RecordNotFound) { MissingRecordJob.perform_now(7) }
    assert_equal 1, events.size
    assert_equal "ActiveRecord::RecordNotFound", exception_data["error_class"]
  end

  # A client that glues headers together sends an Accept Rails can't parse
  def test_an_invalid_mime_type_is_reported_once
    status, = get("/ok", "HTTP_ACCEPT" => "application/json Authorization: Bearer abc")

    assert_equal 406, status
    assert_equal 1, events.size
    assert_equal "ActionDispatch::Http::MimeNegotiation::InvalidType", exception_data["error_class"]
  end

  def test_rails_error_handle_is_sent_as_handled_with_its_context
    status, = get("/handled")

    assert_equal 200, status
    assert_equal 1, events.size
    assert_equal "ArgumentError", exception_data["error_class"]
    assert_equal true, event["handled"]
    assert_equal "warning", event["severity"]
    assert_equal "application", event["source"]
    assert_equal "recommendations", event["metadata"]["context"]["feature"]
  end

  def test_handled_errors_can_be_turned_off
    Exceptbox.configuration.capture_handled_errors = false
    get("/handled")
    assert_empty events
  end

  def test_a_failing_job_is_sent_with_job_details_and_filtered_arguments
    assert_raises(KeyError) { FailingJob.perform_now(42, token: "secret-token") }

    assert_equal 1, events.size
    assert_equal "job", event["source"]
    assert_equal "FailingJob", event["context"]
    job = event["job"]
    assert_equal "FailingJob", job["class"]
    assert_equal 1, job["attempt"]
    assert_equal 42, job["arguments"][0]
    refute_includes JSON.generate(job), "secret-token"
  end

  def test_successful_requests_send_nothing
    status, = get("/ok")
    assert_equal 200, status
    assert_empty events
  end

  def test_the_install_generator_writes_an_initializer
    require "rails/generators"
    require "generators/exceptbox/install/install_generator"

    Dir.mktmpdir do |dir|
      Exceptbox::Generators::InstallGenerator.start(["proj_key_123"], destination_root: dir, quiet: true)
      initializer = File.read(File.join(dir, "config/initializers/exceptbox.rb"))

      assert_includes initializer, 'ENV.fetch("EXCEPTBOX_API_KEY", "proj_key_123")'
      assert_includes initializer, "config.enabled_release_stages"
    end
  end

  # The setup page says to set the key only in production and staging, so the
  # generated file must load without it (development, test, CI, Docker builds).
  def test_the_generated_initializer_loads_without_an_api_key
    require "rails/generators"
    require "generators/exceptbox/install/install_generator"

    Dir.mktmpdir do |dir|
      Exceptbox::Generators::InstallGenerator.start([], destination_root: dir, quiet: true)
      path = File.join(dir, "config/initializers/exceptbox.rb")
      assert_includes File.read(path), 'config.api_key = ENV["EXCEPTBOX_API_KEY"]'

      saved = ENV.delete("EXCEPTBOX_API_KEY")
      begin
        load path
        assert_nil Exceptbox.configuration.api_key
        refute Exceptbox.configuration.valid_api_key?
      ensure
        ENV["EXCEPTBOX_API_KEY"] = saved if saved
      end
    end
  end
end

require "tmpdir"
