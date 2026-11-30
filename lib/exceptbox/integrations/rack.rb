# frozen_string_literal: true

module Exceptbox
  module Integrations
    # Rack middleware: reports exceptions raised while handling a request,
    # with the request details and user. Added automatically in Rails; for
    # Sinatra/Hanami/plain Rack:  use Exceptbox::Integrations::Rack
    class Rack
      def initialize(app)
        @app = app
      end

      def call(env)
        Context.clear!
        Context.current.env = env
        response = @app.call(env)

        # Frameworks that rescue and render the error themselves leave it here
        if (error = env["sinatra.error"] || env["rack.exception"])
          Exceptbox.notify(error, severity: "error", handled: false, source: "request")
        end
        response
      rescue Exception => e # rubocop:disable Lint/RescueException -- re-raised below
        Exceptbox.notify(e, severity: "error", handled: false, source: "request") unless skip?(e)
        raise
      ensure
        Context.clear!
      end

      private

      def skip?(exception)
        exception.is_a?(SignalException) || exception.is_a?(SystemExit)
      end
    end
  end
end
