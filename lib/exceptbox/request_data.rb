# frozen_string_literal: true

module Exceptbox
  # Request details from a Rack env, without depending on Rails. Values are
  # filtered later by the Cleaner (params, headers) and here (URLs).
  module RequestData
    # Headers never worth sending, even filtered
    SKIP_HEADERS = %w[HTTP_COOKIE HTTP_AUTHORIZATION HTTP_PROXY_AUTHORIZATION].freeze

    module_function

    def from_env(env, config)
      return nil unless env.is_a?(Hash)

      {
        "url"         => Cleaner.clean_url(url(env), config.filters),
        "http_method" => env["REQUEST_METHOD"],
        "params"      => params(env),
        "headers"     => headers(env),
        "client_ip"   => client_ip(env),
        "referer"     => Cleaner.clean_url(env["HTTP_REFERER"], config.filters),
        "request_id"  => env["action_dispatch.request_id"] || env["HTTP_X_REQUEST_ID"]
      }.compact
    rescue StandardError
      nil
    end

    def url(env)
      scheme = env["HTTP_X_FORWARDED_PROTO"]&.split(",")&.first || env["rack.url_scheme"] || "http"
      host   = env["HTTP_X_FORWARDED_HOST"]&.split(",")&.last&.strip || env["HTTP_HOST"] || env["SERVER_NAME"]
      path   = "#{env['SCRIPT_NAME']}#{env['PATH_INFO']}"
      query  = env["QUERY_STRING"].to_s
      "#{scheme}://#{host}#{path}#{"?#{query}" unless query.empty?}"
    end

    # Rails has already parsed (and filtered) params; for plain Rack apps use
    # the query string and form body, which Rack has usually parsed already.
    def params(env)
      if env["action_dispatch.parameter_filter"] && env["action_dispatch.request.parameters"]
        env["action_dispatch.request.parameters"]
      elsif defined?(::Rack::Request)
        request = ::Rack::Request.new(env)
        request.GET.merge(request.POST)
      end
    rescue StandardError
      nil
    end

    def headers(env)
      env.each_with_object({}) do |(key, value), out|
        next unless key.start_with?("HTTP_") && value.is_a?(String)
        next if SKIP_HEADERS.include?(key)

        name = key.delete_prefix("HTTP_").split("_").map(&:capitalize).join("-")
        out[name] = value
      end
    end

    def client_ip(env)
      return env["action_dispatch.remote_ip"].to_s if env["action_dispatch.remote_ip"]

      forwarded = env["HTTP_X_FORWARDED_FOR"].to_s.split(",").map(&:strip).reject(&:empty?)
      forwarded.first || env["REMOTE_ADDR"]
    end
  end
end
