# frozen_string_literal: true

require "time"

module Exceptbox
  # One occurrence of an error, as it will be sent. before_notify callbacks
  # (and the block given to Exceptbox.notify) receive it and can change it:
  #
  #   config.before_notify do |event|
  #     event.ignore! if event.exception.message.include?("timeout")
  #     event.severity = "warning" if event.exception.is_a?(Net::ReadTimeout)
  #     event.add_metadata(:account, plan: Current.account&.plan)
  #     event.grouping_hash = "payments-timeout"   # force a custom group
  #   end
  class Event
    SEVERITIES = %w[error warning info].freeze
    MAX_CAUSES = 5

    attr_reader :exception, :metadata, :breadcrumbs
    attr_accessor :severity, :handled, :source, :context, :user, :grouping_hash,
                  :request, :job, :app_type

    def initialize(exception, config:, handled:, severity:, source:)
      @exception = exception
      @config    = config
      @handled   = handled
      @severity  = SEVERITIES.include?(severity.to_s) ? severity.to_s : "error"
      @source    = source
      @metadata  = {}
      @breadcrumbs = []
      @ignored   = false
      @timestamp = Time.now.utc
    end

    def add_metadata(section, data = nil, value = nil)
      data = { data => value } unless data.is_a?(Hash)
      (@metadata[section.to_s] ||= {}).merge!(data.transform_keys(&:to_s))
    end

    def add_breadcrumbs(crumbs)
      @breadcrumbs.concat(crumbs)
    end

    def ignore!
      @ignored = true
    end

    def ignored?
      @ignored
    end

    # The JSON-ready hash sent to the API (payload version 1).
    def to_h
      filters = @config.filters
      {
        "exceptions"    => exceptions,
        "severity"      => SEVERITIES.include?(@severity.to_s) ? @severity.to_s : "error",
        "handled"       => !!@handled,
        "source"        => @source,
        "context"       => @context,
        "grouping_hash" => @grouping_hash,
        "timestamp"     => @timestamp.iso8601(3),
        "app"           => {
          "release_stage" => @config.release_stage,
          "version"       => @config.app_version,
          "type"          => @app_type || @config.app_type
        }.compact,
        "device"        => {
          "hostname"         => @config.hostname,
          "runtime_versions" => runtime_versions
        }.compact,
        "user"          => user_hash && Cleaner.clean(user_hash, []),
        "request"       => @request && Cleaner.clean(@request, filters),
        "job"           => @job && Cleaner.clean(@job, filters),
        "breadcrumbs"   => Cleaner.clean(@breadcrumbs, filters),
        "metadata"      => Cleaner.clean(@metadata, filters)
      }.reject { |_, v| v.nil? || (v.respond_to?(:empty?) && v.empty?) }
    end

    private

    # Outermost first, then its causes ("raised while handling ...").
    def exceptions
      list = []
      current = @exception
      seen = {}
      while current && list.size <= MAX_CAUSES && !seen[current.object_id]
        seen[current.object_id] = true
        list << {
          "error_class" => current.class.name || current.class.to_s,
          "message"     => Cleaner.truncate(current.message.to_s.dup.force_encoding(Encoding::UTF_8).scrub),
          "stacktrace"  => Stacktrace.frames(current.backtrace, @config)
        }
        current = current.cause
      end
      list
    end

    def user_hash
      case @user
      when nil then nil
      when Hash
        @user.transform_keys(&:to_s).slice("id", "email", "name")
      else
        {
          "id"    => try_call(@user, :id),
          "email" => try_call(@user, :email),
          "name"  => user_name(@user)
        }.compact
      end
    end

    def user_name(user)
      full = [try_call(user, :first_name), try_call(user, :last_name)].compact.map(&:to_s).reject(&:empty?).join(" ")
      return full unless full.empty?

      %i[full_name name display_name username].each do |field|
        value = try_call(user, field)
        return value.to_s if value && !value.to_s.empty?
      end
      nil
    end

    def try_call(object, method)
      object.respond_to?(method) ? object.public_send(method) : nil
    rescue StandardError
      nil
    end

    def runtime_versions
      versions = { "ruby" => RUBY_VERSION }
      versions["rails"] = ::Rails.version if defined?(::Rails) && ::Rails.respond_to?(:version)
      versions["rack"] = ::Rack.release if defined?(::Rack) && ::Rack.respond_to?(:release)
      versions["sidekiq"] = ::Sidekiq::VERSION if defined?(::Sidekiq::VERSION)
      versions
    end
  end
end
