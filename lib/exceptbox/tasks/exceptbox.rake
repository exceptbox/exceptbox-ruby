# frozen_string_literal: true

namespace :exceptbox do
  desc "Send a test error to Exceptbox to check the setup"
  task test: :environment do
    config = Exceptbox.configuration

    abort "Exceptbox: no API key. Set EXCEPTBOX_API_KEY or config.api_key." unless config.valid_api_key?

    unless config.notify_release_stage?
      puts "Exceptbox: release stage #{config.release_stage.inspect} is not in enabled_release_stages " \
           "#{config.enabled_release_stages.inspect}; sending the test anyway."
    end

    stages = config.enabled_release_stages
    config.enabled_release_stages = nil
    config.async = false

    status = nil
    original = Exceptbox::Delivery.transport
    Exceptbox::Delivery.transport = lambda do |*args|
      result = original.call(*args)
      status = Array(result).first
      result
    end

    begin
      raise Exceptbox::TestError, "Test error from #{config.app_type || 'Ruby'} (rake exceptbox:test)"
    rescue Exceptbox::TestError => e
      Exceptbox.notify(e, severity: "info", source: "test")
    ensure
      Exceptbox::Delivery.transport = original
      config.enabled_release_stages = stages
    end

    case status
    when 200..299 then puts "Exceptbox: test error sent to #{config.endpoint}. It should appear in your dashboard."
    when 401, 403 then abort "Exceptbox: the API key was rejected (HTTP #{status})."
    when nil      then abort "Exceptbox: could not reach #{config.endpoint}. See the log for details."
    else               abort "Exceptbox: unexpected response HTTP #{status}."
    end
  end
end
