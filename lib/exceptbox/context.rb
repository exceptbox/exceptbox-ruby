# frozen_string_literal: true

module Exceptbox
  # Per-request / per-job state: user, metadata, breadcrumbs, the Rack env.
  #
  # Stored in Thread.current[], which Ruby keeps per fiber, so concurrent
  # requests (threads in Puma, fibers in Falcon) never see each other's data.
  # The integrations clear it at the start and end of every request and job.
  class Context
    KEY = :__exceptbox_context

    attr_accessor :env, :job, :user, :context_name
    attr_reader :metadata, :breadcrumbs

    def self.current
      Thread.current[KEY] ||= new
    end

    def self.clear!
      Thread.current[KEY] = nil
    end

    # Runs the block with a fresh context and restores the previous one after
    # (a job run inline inside a request must not wipe the request's data).
    def self.isolate
      previous = Thread.current[KEY]
      Thread.current[KEY] = new
      yield
    ensure
      Thread.current[KEY] = previous
    end

    def initialize
      @metadata    = {}
      @breadcrumbs = []
    end

    def add_metadata(section, data)
      (@metadata[section.to_s] ||= {}).merge!(stringify(data))
    end

    def add_breadcrumb(crumb, max)
      @breadcrumbs << crumb
      @breadcrumbs.shift while @breadcrumbs.size > max
    end

    private

    def stringify(data)
      data.to_h.each_with_object({}) { |(k, v), out| out[k.to_s] = v }
    end
  end
end
