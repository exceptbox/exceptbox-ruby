# frozen_string_literal: true

module Exceptbox
  module Integrations
    # Reports exceptions raised inside ActiveJob jobs, with the job details.
    # Included into ActiveJob::Base by the Railtie.
    module ActiveJob
      def self.included(base)
        base.around_perform do |job, block|
          Context.isolate do
            Context.current.job = Exceptbox::Integrations::ActiveJob.details(job)
            Context.current.context_name = job.class.name
            begin
              block.call
            rescue Exception => e # rubocop:disable Lint/RescueException -- re-raised below
              unless e.is_a?(SignalException) || e.is_a?(SystemExit)
                Exceptbox.notify(e, severity: "error", handled: false, source: "job")
              end
              raise
            end
          end
        end
      end

      # Only standard ActiveJob attributes; arguments are serialized the way
      # ActiveJob stores them (records become GlobalIDs, never full rows).
      def self.details(job)
        {
          "class"       => job.class.name,
          "id"          => job.job_id,
          "provider_id" => job.provider_job_id,
          "queue"       => job.queue_name,
          "priority"    => job.priority,
          "attempt"     => job.executions,
          "enqueued_at" => job.enqueued_at,
          "arguments"   => arguments(job),
          "adapter"     => job.class.queue_adapter_name
        }.compact
      rescue StandardError
        { "class" => job.class.name }
      end

      def self.arguments(job)
        ::ActiveJob::Arguments.serialize(job.arguments)
      rescue StandardError
        Array(job.arguments).map { |arg| arg.inspect[0, 200] }
      end
    end
  end
end
