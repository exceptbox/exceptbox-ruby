# frozen_string_literal: true

require "json"
require "net/http"
require "uri"
require "zlib"
require "stringio"

module Exceptbox
  # Sends a batch of events to the Exceptbox API:
  #
  #   POST {endpoint}/v1/events
  #   Exceptbox-Api-Key: <project api key>
  #   Content-Type: application/json, Content-Encoding: gzip
  #   { "payload_version": 1, "notifier": {...}, "events": [ ... ] }
  #
  # Never raises. Returns the HTTP status (or nil when the request failed).
  module Delivery
    PAYLOAD_VERSION = 1
    NOTIFIER = {
      "name"    => "exceptbox-ruby",
      "version" => Exceptbox::VERSION,
      "url"     => "https://github.com/exceptbox/exceptbox-ruby"
    }.freeze

    class << self
      # Replaceable for tests: ->(url, body, headers) { status }
      attr_writer :transport

      def deliver(events, config)
        return nil if events.empty?
        return nil if backing_off?

        body = gzip(JSON.generate(
          "payload_version" => PAYLOAD_VERSION,
          "notifier"        => NOTIFIER,
          "events"          => events
        ))
        headers = {
          "Content-Type"              => "application/json",
          "Content-Encoding"          => "gzip",
          "Exceptbox-Api-Key"         => config.api_key.to_s,
          "Exceptbox-Payload-Version" => PAYLOAD_VERSION.to_s,
          "User-Agent"                => "exceptbox-ruby/#{Exceptbox::VERSION} ruby/#{RUBY_VERSION}"
        }

        status, retry_after = transport.call(config.events_url, body, headers, config)
        handle_status(status, retry_after, events.size, config)
        status
      rescue *Exceptbox::INTERNAL_ERRORS => e
        config.logger&.warn("Failed to send #{events.size} event(s): #{e.class}: #{e.message}")
        nil
      end

      def transport
        @transport ||= method(:http_post)
      end

      def reset!
        @transport = nil
        @backoff_until = nil
      end

      private

      def http_post(url, body, headers, config)
        uri = URI.parse(url)
        proxy = config.proxy && URI.parse(config.proxy)
        http = Net::HTTP.new(uri.host, uri.port, proxy&.host, proxy&.port, proxy&.user, proxy&.password)
        http.use_ssl = uri.scheme == "https"
        http.open_timeout = config.timeout
        http.read_timeout = config.timeout
        http.write_timeout = config.timeout if http.respond_to?(:write_timeout=)

        request = Net::HTTP::Post.new(uri.request_uri, headers)
        request.body = body
        response = http.request(request)
        [response.code.to_i, response["Retry-After"]]
      end

      def handle_status(status, retry_after, count, config)
        case status
        when 200..299 then nil
        when 401, 403
          config.logger&.error("Events rejected: invalid or revoked API key (check config.api_key)")
        when 413
          config.logger&.warn("#{count} event(s) rejected: payload too large")
        when 429
          # Over the plan's quota or rate limit: wait as long as the API asks
          seconds = retry_after.to_i.positive? ? retry_after.to_i : 60
          @backoff_until = now + [seconds, 3600].min
          config.logger&.warn("Rate limited, pausing delivery for #{seconds}s (#{count} event(s) dropped)")
        when 500..599
          @backoff_until = now + 10
          config.logger&.warn("Server error #{status}, #{count} event(s) dropped")
        end
      end

      def backing_off?
        @backoff_until && now < @backoff_until
      end

      def now
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end

      def gzip(string)
        io = StringIO.new
        gz = Zlib::GzipWriter.new(io)
        gz.write(string)
        gz.close
        io.string
      end
    end
  end
end
