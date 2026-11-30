# frozen_string_literal: true

require "rails/railtie"

module Exceptbox
  module Integrations
    # Wires Exceptbox into a Rails app: request middleware, ActiveJob,
    # Rails.error, Sidekiq, breadcrumbs, crash reporting, and sensible
    # defaults (project root, release stage, the app's filter_parameters).
    class Railtie < ::Rails::Railtie
      initializer "exceptbox.middleware" do |app|
        app.config.middleware.use Exceptbox::Integrations::Rack
      end

      initializer "exceptbox.active_job" do
        ActiveSupport.on_load(:active_job) do
          require "exceptbox/integrations/active_job"
          include Exceptbox::Integrations::ActiveJob
        end
      end

      initializer "exceptbox.defaults", before: :load_config_initializers do |app|
        config = Exceptbox.configuration
        config.project_root = ::Rails.root.to_s
        config.release_stage = ENV["EXCEPTBOX_RELEASE_STAGE"] || ::Rails.env.to_s
        config.app_type ||= "rails"
        config.logger = ::Rails.logger if ::Rails.logger
      end

      config.after_initialize do |app|
        config = Exceptbox.configuration

        # The app's own filter list (passwords, tokens...) applies too
        extra = Array(app.config.filter_parameters).select { |f| f.is_a?(String) || f.is_a?(Symbol) || f.is_a?(Regexp) }
        config.filters = (Array(config.filters) + extra.map { |f| f.is_a?(Regexp) ? f : f.to_s }).uniq

        ::Rails.error.subscribe(Exceptbox::Integrations::ErrorSubscriber.new) if ::Rails.respond_to?(:error)
        Exceptbox::Breadcrumbs.subscribe_to_rails! if config.breadcrumbs

        # Gems load in Gemfile order: Sidekiq may load after Exceptbox
        if defined?(::Sidekiq)
          require "exceptbox/integrations/sidekiq"
          Exceptbox::Integrations::Sidekiq.install!
        end
      end

      rake_tasks do
        Exceptbox::Integrations::AtExit.install!
        load File.expand_path("../tasks/exceptbox.rake", __dir__)
      end

      runner do
        Exceptbox::Integrations::AtExit.install!
      end

      generators do
        require "generators/exceptbox/install/install_generator"
      end
    end
  end
end

require "exceptbox/integrations/error_subscriber"
