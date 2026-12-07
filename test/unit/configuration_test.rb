# frozen_string_literal: true

require "test_helper"

class ConfigurationTest < Minitest::Test
  def with_env(vars)
    old = vars.keys.to_h { |k| [k, ENV[k]] }
    vars.each { |k, v| ENV[k] = v }
    yield
  ensure
    old.each { |k, v| ENV[k] = v }
  end

  def test_defaults
    config = Exceptbox::Configuration.new

    assert_equal "https://api.exceptbox.com/v1/events", config.events_url
    assert_equal %w[production staging], config.enabled_release_stages
    assert config.async
    assert config.send_code
    assert_includes config.filters, "password"
    assert_includes config.ignore_classes, "ActionController::RoutingError"
    refute_includes config.ignore_classes, "ActionController::UnknownFormat"
    refute_includes config.ignore_classes, "AbstractController::ActionNotFound"
    refute_includes config.ignore_classes, "ActionDispatch::Http::MimeNegotiation::InvalidType"
    assert_empty config.ignore_request_classes
  end

  def test_settings_can_come_from_the_environment
    with_env("EXCEPTBOX_API_KEY" => "env-key", "EXCEPTBOX_ENDPOINT" => "https://eu.exceptbox.test/",
             "EXCEPTBOX_RELEASE_STAGE" => "staging", "EXCEPTBOX_APP_VERSION" => "abcdef1234567890") do
      config = Exceptbox::Configuration.new

      assert_equal "env-key", config.api_key
      assert_equal "https://eu.exceptbox.test/v1/events", config.events_url
      assert_equal "staging", config.release_stage
      assert_equal "abcdef123456", config.app_version
    end
  end

  def test_app_version_falls_back_to_a_capistrano_revision_file
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "REVISION"), "0123456789abcdef\n")
      config = Exceptbox::Configuration.new
      config.project_root = dir
      with_env("EXCEPTBOX_APP_VERSION" => nil, "GIT_COMMIT" => nil, "SOURCE_VERSION" => nil,
               "HEROKU_SLUG_COMMIT" => nil, "RENDER_GIT_COMMIT" => nil, "KAMAL_VERSION" => nil) do
        assert_equal "0123456789ab", config.app_version
      end
    end
  end

  def test_release_stage_check
    config = Exceptbox::Configuration.new
    config.release_stage = "production"
    assert config.notify_release_stage?

    config.release_stage = "test"
    refute config.notify_release_stage?

    config.enabled_release_stages = nil
    assert config.notify_release_stage?
  end
end

require "tmpdir"
