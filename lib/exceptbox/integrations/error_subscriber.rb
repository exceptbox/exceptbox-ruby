# frozen_string_literal: true

module Exceptbox
  module Integrations
    # Receives everything reported through Rails' error reporter:
    #
    #   Rails.error.handle { ... }    # swallowed errors, sent as handled
    #   Rails.error.report(error)     # explicitly reported errors
    #
    # Unhandled request/job errors also pass through here; the Rack and job
    # integrations have usually reported them already (they are sent once).
    class ErrorSubscriber
      def report(error, handled:, severity:, context:, source: nil)
        return if handled && !Exceptbox.configuration.capture_handled_errors

        Exceptbox.notify(
          error,
          severity: severity.to_s,
          handled: handled,
          source: source || "rails.error",
          metadata: metadata_for(context)
        )
      end

      private

      # Rails passes live objects (controller, job) in the context: keep the
      # plain data only.
      def metadata_for(context)
        data = context.to_h.reject { |key, _| %i[controller job].include?(key.to_sym) }
        data.empty? ? nil : { "context" => data }
      rescue StandardError
        nil
      end
    end
  end
end
