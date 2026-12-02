# frozen_string_literal: true

require "exceptbox/version"
require "exceptbox/configuration"
require "exceptbox/context"
require "exceptbox/cleaner"
require "exceptbox/stacktrace"
require "exceptbox/event"
require "exceptbox/request_data"
require "exceptbox/breadcrumbs"
require "exceptbox/delivery"
require "exceptbox/async_queue"
require "exceptbox/integrations/rack"
require "exceptbox/integrations/at_exit"

# Exceptbox: error monitoring for Ruby and Rails.
#
#   Exceptbox.configure do |config|
#     config.api_key = ENV["EXCEPTBOX_API_KEY"]
#   end
#
#   Exceptbox.notify(exception)                      # report a rescued exception
#   Exceptbox.notify("Payment provider timed out")   # or just a message
#   Exceptbox.notify(e, severity: "info") { |event| event.add_metadata(:order, id: 42) }
#
#   Exceptbox.set_user(current_user)                 # attach the user to errors in this request/job
#   Exceptbox.add_metadata(:account, plan: "pro")    # extra data, shown as a tab in the dashboard
#   Exceptbox.leave_breadcrumb("Charged card", { amount: 100 })
module Exceptbox
  # Raised by `rake exceptbox:test` to check the setup end to end.
  class TestError < StandardError; end

  # Errors Exceptbox's own code must never let escape into the app: beyond
  # StandardError, a stack overflow, running out of memory, or a load error
  # in user code it calls. Signals and exit still propagate.
  INTERNAL_ERRORS = [StandardError, SystemStackError, NoMemoryError, ScriptError].freeze

  class << self
    def configuration
      @configuration ||= Configuration.new
    end

    def configure
      yield configuration
      configuration.logger&.warn("No API key set; errors will not be sent") unless configuration.valid_api_key?
      configuration
    end

    # Reports an exception (or a message). Never raises: a failure here must
    # not replace the app's original error. Returns true when the event was
    # accepted for sending.
    #
    # Rescued exceptions default to severity "warning"; unhandled ones (from
    # the integrations) are "error".
    def notify(exception, severity: "warning", handled: true, metadata: nil, context: nil, source: "notify", &block)
      config = configuration
      return false unless config.valid_api_key? && config.notify_release_stage?

      exception = normalize(exception)
      return false unless exception
      return false if already_notified?(exception)
      return false if config.ignored?(exception, request: request_source?(source))

      event = build_event(exception, config, severity: severity, handled: handled, source: source, context: context)
      metadata&.each { |section, data| event.add_metadata(section, data) }
      block&.call(event)
      return false if event.ignored? || rejected_by_callbacks?(event, config)

      mark_notified(exception)
      deliver(event.to_h, config)
    rescue *INTERNAL_ERRORS => e
      log_internal_error(e)
      false
    end

    def set_user(user)
      Context.current.user = user
    end

    def add_metadata(section, data)
      Context.current.add_metadata(section, data)
    end

    def leave_breadcrumb(name, metadata = {}, type: "manual")
      Breadcrumbs.leave(name, metadata, type: type)
    end

    # Context shown as the error's location, e.g. "PaymentsController#create"
    def set_context(name)
      Context.current.context_name = name.to_s
    end

    # Sends everything still queued (e.g. at the end of a short script).
    def flush(timeout: AsyncQueue::SHUTDOWN_TIMEOUT)
      @queue&.flush(timeout: timeout)
    end

    def reset!
      @queue&.shutdown
      @queue = nil
      @configuration = nil
      Context.clear!
      Delivery.reset!
    end

    private

    def log_internal_error(error)
      configuration.logger&.error("Failed to notify: #{error.class}: #{error.message}")
    rescue *INTERNAL_ERRORS
      nil
    end

    def normalize(exception)
      exception = message_exception(exception) if exception.is_a?(String)
      return nil unless exception.is_a?(Exception)

      # A view error reaches the middleware wrapped in ActionView::Template::Error;
      # report what really failed (and keep ignored classes ignored).
      if defined?(::ActionView::Template::Error) && exception.is_a?(::ActionView::Template::Error) && exception.cause
        exception = exception.cause
      end
      exception
    end

    def message_exception(message)
      error = RuntimeError.new(message)
      error.set_backtrace(caller_locations.reject { |loc| loc.path.include?("/lib/exceptbox") }.map(&:to_s))
      error
    end

    def build_event(exception, config, severity:, handled:, source:, context:)
      current = Context.current
      event = Event.new(exception, config: config, handled: handled, severity: severity, source: source)
      event.context = context || current.context_name || controller_action(current.env)
      event.request = RequestData.from_env(current.env, config) if current.env
      event.job     = current.job
      event.user    = current.user || resolve_user(current.env, config)
      current.metadata.each { |section, data| event.add_metadata(section, data) }
      event.add_breadcrumbs(current.breadcrumbs.dup)
      event
    end

    # "OrdersController#create", from what Rails' router stored in the env
    def controller_action(env)
      return nil unless env.is_a?(Hash)

      if (controller = env["action_controller.instance"])
        "#{controller.class.name}##{controller.action_name}"
      elsif (params = env["action_dispatch.request.path_parameters"]) && params[:controller]
        "#{params[:controller].split('/').map { |part| part.split('_').map(&:capitalize).join }.join('::')}Controller##{params[:action]}"
      end
    rescue StandardError
      nil
    end

    def resolve_user(env, config)
      resolver = config.current_user
      return nil unless resolver.respond_to?(:call)

      resolver.arity.zero? ? resolver.call : resolver.call(env)
    rescue StandardError
      nil
    end

    def rejected_by_callbacks?(event, config)
      config.before_notify_callbacks.any? do |callback|
        result = callback.call(event)
        result == false || event.ignored?
      rescue StandardError => e
        config.logger&.warn("before_notify callback failed: #{e.class}: #{e.message}")
        false
      end
    end

    def deliver(payload, config)
      if config.async
        (@queue ||= AsyncQueue.new(config)).push(payload)
      else
        Delivery.deliver([payload], config)
        true
      end
    end

    # The same exception can pass through several layers (job hook, Rack
    # middleware, Rails' executor): report it once.
    def already_notified?(exception)
      exception.instance_variable_defined?(:@__exceptbox_notified)
    end

    def mark_notified(exception)
      exception.instance_variable_set(:@__exceptbox_notified, true)
    rescue FrozenError
      nil
    end

    def request_source?(source)
      %w[request application.action_dispatch].include?(source.to_s)
    end
  end
end

require "exceptbox/integrations/sidekiq" if defined?(::Sidekiq)
require "exceptbox/integrations/railtie" if defined?(::Rails::Railtie)
