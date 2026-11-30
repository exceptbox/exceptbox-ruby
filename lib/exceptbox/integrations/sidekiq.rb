# frozen_string_literal: true

module Exceptbox
  module Integrations
    # Sidekiq server middleware: reports exceptions raised by Sidekiq jobs
    # (including ActiveJob jobs running on Sidekiq; those are sent once).
    class Sidekiq
      def call(_worker, job, queue)
        Context.isolate do
          Context.current.job = details(job, queue)
          Context.current.context_name = job["wrapped"] || job["class"]
          begin
            yield
          rescue Exception => e # rubocop:disable Lint/RescueException -- re-raised below
            unless e.is_a?(SignalException) || e.is_a?(SystemExit)
              Exceptbox.notify(e, severity: "error", handled: false, source: "sidekiq")
            end
            raise
          end
        end
      end

      def self.install!
        return if @installed || !defined?(::Sidekiq)

        @installed = true
        ::Sidekiq.configure_server do |config|
          config.server_middleware { |chain| chain.add(Exceptbox::Integrations::Sidekiq) }
        end
      end

      private

      def details(job, queue)
        {
          "class"       => job["wrapped"] || job["class"],
          "id"          => job["jid"],
          "queue"       => queue,
          "attempt"     => job["retry_count"].to_i + 1,
          "retry"       => job["retry"],
          "enqueued_at" => job["enqueued_at"],
          "arguments"   => job["args"]
        }.compact
      end
    end
  end
end

Exceptbox::Integrations::Sidekiq.install!
