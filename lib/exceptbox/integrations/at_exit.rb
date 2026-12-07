# frozen_string_literal: true

module Exceptbox
  module Integrations
    # Reports the exception that is about to crash the process: a failing rake
    # task, `rails runner` script, or any Ruby script. Sent synchronously,
    # because the process is about to end.
    module AtExit
      # Rake rescues a failing task's exception and calls exit(false), so
      # at_exit only sees a SystemExit. This is where Rake still has the
      # original exception.
      module RakeApplication
        def exit_because_of_exception(exception)
          # "import[secret]" => "import": arguments may hold sensitive values
          tasks = Array(top_level_tasks).map { |task| task.to_s[/\A[^\[]+/] }.compact
          AtExit.report(exception, context: tasks.empty? ? nil : tasks.join(" "))
          super
        end
      end

      module_function

      def install!
        # Before the guard: Rake may be loaded after the first call
        ::Rake::Application.prepend(RakeApplication) if defined?(::Rake::Application)
        return if @installed

        @installed = true
        at_exit { report($!) }
      end

      def report(exception, context: nil)
        return if exception.nil? || exception.is_a?(SystemExit) || exception.is_a?(SignalException)

        config = Exceptbox.configuration
        return unless config.report_crashes

        async = config.async
        config.async = false
        Exceptbox.notify(exception, severity: "error", handled: false, source: "process", context: context)
      ensure
        config.async = async if config
      end
    end
  end
end
