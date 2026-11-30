# frozen_string_literal: true

module Exceptbox
  module Integrations
    # Reports the exception that is about to crash the process: a failing rake
    # task, `rails runner` script, or any Ruby script. Sent synchronously,
    # because the process is about to end.
    module AtExit
      module_function

      def install!
        return if @installed

        @installed = true
        at_exit { report($!) }
      end

      def report(exception)
        return if exception.nil? || exception.is_a?(SystemExit) || exception.is_a?(SignalException)

        config = Exceptbox.configuration
        return unless config.report_crashes

        async = config.async
        config.async = false
        Exceptbox.notify(exception, severity: "error", handled: false, source: "process")
      ensure
        config.async = async if config
      end
    end
  end
end
