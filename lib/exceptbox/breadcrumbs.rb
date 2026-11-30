# frozen_string_literal: true

require "time"

module Exceptbox
  # The steps leading up to an error: controller actions, SQL queries, jobs
  # enqueued, mails sent, and anything you add with Exceptbox.leave_breadcrumb.
  module Breadcrumbs
    TYPES = %w[request sql job mail cache log manual].freeze
    MAX_MESSAGE = 500

    module_function

    def leave(name, metadata = {}, type: "manual", duration: nil)
      config = Exceptbox.configuration
      return unless config.breadcrumbs

      message = name.to_s
      message = "#{message[0, MAX_MESSAGE]}…" if message.length > MAX_MESSAGE
      Context.current.add_breadcrumb(
        {
          "timestamp"   => Time.now.utc.iso8601(3),
          "type"        => TYPES.include?(type.to_s) ? type.to_s : "manual",
          "name"        => message,
          "metadata"    => metadata.nil? || metadata.empty? ? nil : metadata,
          "duration_ms" => duration&.round(1)
        }.compact,
        config.max_breadcrumbs
      )
    rescue StandardError
      nil
    end

    # Rails instrumentation (called by the Railtie).
    def subscribe_to_rails!
      return if @subscribed || !defined?(::ActiveSupport::Notifications)

      @subscribed = true

      subscribe("sql.active_record") do |event|
        name = event.payload[:name].to_s
        sql  = event.payload[:sql].to_s
        next if name == "SCHEMA" || sql.empty? || sql.start_with?("BEGIN", "COMMIT", "RELEASE", "SAVEPOINT")

        leave(sql, { "name" => name.empty? ? nil : name, "cached" => event.payload[:cached] || nil }.compact,
              type: "sql", duration: event.duration)
      end

      subscribe("start_processing.action_controller") do |event|
        p = event.payload
        leave("#{p[:controller]}##{p[:action]}", { "method" => p[:method], "path" => p[:path] }.compact, type: "request")
      end

      subscribe("enqueue.active_job") do |event|
        job = event.payload[:job]
        leave("Enqueued #{job.class.name}", { "queue" => job.queue_name }, type: "job")
      end

      subscribe("deliver.action_mailer") do |event|
        leave("Sent #{event.payload[:mailer]}", {}, type: "mail", duration: event.duration)
      end
    end

    def subscribe(name, &block)
      ::ActiveSupport::Notifications.subscribe(name) do |*args|
        event = args.first.is_a?(::ActiveSupport::Notifications::Event) ? args.first : ::ActiveSupport::Notifications::Event.new(*args)
        block.call(event)
      rescue StandardError
        nil
      end
    end
  end
end
