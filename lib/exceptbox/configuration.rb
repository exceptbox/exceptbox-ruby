# frozen_string_literal: true

require "logger"
require "socket"

module Exceptbox
  # All settings, with defaults that work for a typical Rails app. Most apps
  # only set the API key:
  #
  #   Exceptbox.configure do |config|
  #     config.api_key = ENV["EXCEPTBOX_API_KEY"]
  #   end
  class Configuration
    DEFAULT_ENDPOINT = "https://api.exceptbox.com"

    # Normal in a web app (404s, bad requests); never worth an alert.
    DEFAULT_IGNORE_CLASSES = %w[
      AbstractController::ActionNotFound
      ActionController::BadRequest
      ActionController::InvalidAuthenticityToken
      ActionController::InvalidCrossOriginRequest
      ActionController::MethodNotAllowed
      ActionController::NotImplemented
      ActionController::ParameterMissing
      ActionController::RoutingError
      ActionController::UnknownFormat
      ActionController::UnknownHttpMethod
      ActionDispatch::Http::MimeNegotiation::InvalidType
      ActionDispatch::Http::Parameters::ParseError
      Rack::QueryParser::InvalidParameterError
      Rack::QueryParser::ParameterTypeError
      Sinatra::NotFound
    ].freeze

    # A 404 in a web request, but a real failure in a job or script.
    DEFAULT_IGNORE_REQUEST_CLASSES = %w[ActiveRecord::RecordNotFound].freeze

    # Keys whose values are replaced with "[FILTERED]" anywhere in the payload
    # (params, headers, metadata, job arguments). Matched case-insensitively as
    # substrings, so "user_password" and "X-Api-Token" are filtered too.
    DEFAULT_FILTERS = %w[
      password passwd secret token api_key apikey access_key authorization
      cookie session csrf credit_card card_number cvv cvc ssn private_key
    ].freeze

    # --- Where to send -------------------------------------------------------
    attr_accessor :api_key, :endpoint, :timeout, :proxy

    # --- What to send --------------------------------------------------------
    # The stage this app runs in ("production", "staging"...) and the stages
    # that report. Errors from other stages (development, test) are dropped.
    attr_accessor :release_stage, :enabled_release_stages
    attr_accessor :app_version, :app_type, :hostname
    attr_accessor :project_root          # frames under it are "your code"
    attr_accessor :send_code             # send source lines around your frames
    attr_accessor :ignore_classes, :ignore_request_classes
    attr_accessor :filters               # see DEFAULT_FILTERS
    attr_accessor :max_breadcrumbs, :breadcrumbs
    attr_accessor :capture_handled_errors # Rails.error.handle / report
    attr_accessor :report_crashes         # exception that ends a rake task / script

    # ->(context) { user }: context is the Rack env of the request. A plain
    # Hash ({ id:, email:, name: }) or any object with those methods works.
    attr_accessor :current_user

    # --- How to send ---------------------------------------------------------
    attr_accessor :async, :max_queue_size, :batch_size
    attr_accessor :logger

    # Callables run before each event is sent: ->(event) { ... }. They can
    # change the event (event.add_metadata, event.severity = ...) or drop it
    # by returning false / calling event.ignore!.
    attr_reader :before_notify_callbacks

    def initialize
      @api_key                = ENV["EXCEPTBOX_API_KEY"]
      @endpoint               = ENV.fetch("EXCEPTBOX_ENDPOINT", DEFAULT_ENDPOINT)
      @timeout                = 5
      @proxy                  = nil
      @release_stage          = ENV["EXCEPTBOX_RELEASE_STAGE"] || detect_release_stage
      @enabled_release_stages = %w[production staging]
      @app_version            = nil
      @app_type               = nil
      @hostname               = safe_hostname
      @project_root           = nil
      @send_code              = true
      @ignore_classes         = DEFAULT_IGNORE_CLASSES.dup
      @ignore_request_classes = DEFAULT_IGNORE_REQUEST_CLASSES.dup
      @filters                = DEFAULT_FILTERS.dup
      @max_breadcrumbs        = 25
      @breadcrumbs            = true
      @capture_handled_errors = true
      @report_crashes         = true
      @current_user           = nil
      @async                  = true
      @max_queue_size         = 100
      @batch_size             = 10
      @logger                 = Logger.new($stderr, progname: "Exceptbox")
      @before_notify_callbacks = []
    end

    def before_notify(callable = nil, &block)
      @before_notify_callbacks << (callable || block)
    end

    def app_version
      @app_version ||= detect_app_version
    end

    def project_root
      @project_root ||= (defined?(::Rails) && ::Rails.respond_to?(:root) && ::Rails.root&.to_s) || Dir.pwd
    end

    # Sends only when there's a key and this stage is enabled.
    def notify_release_stage?
      stages = enabled_release_stages
      stages.nil? || Array(stages).map(&:to_s).include?(release_stage.to_s)
    end

    def valid_api_key?
      api_key.is_a?(String) && !api_key.strip.empty?
    end

    def ignored?(exception, request: false)
      names = exception.class.ancestors.map(&:name)
      list  = Array(ignore_classes)
      list += Array(ignore_request_classes) if request
      list.any? { |klass| names.include?(klass.to_s) }
    end

    def events_url
      "#{endpoint.to_s.chomp('/')}/v1/events"
    end

    private

    def detect_release_stage
      (defined?(::Rails) && ::Rails.respond_to?(:env) && ::Rails.env.to_s) ||
        ENV["RACK_ENV"] || ENV["RAILS_ENV"] || "production"
    end

    # Deployed version: env vars set by common hosts, Capistrano's REVISION
    # file, then git.
    def detect_app_version
      from_env = ENV.values_at(
        "EXCEPTBOX_APP_VERSION", "HEROKU_SLUG_COMMIT", "RENDER_GIT_COMMIT", "SOURCE_VERSION", "GIT_COMMIT", "KAMAL_VERSION"
      ).compact.first
      return from_env[0, 12] if from_env

      revision = File.join(project_root, "REVISION")
      return File.read(revision).strip[0, 12] if File.file?(revision)

      sha = `git -C #{project_root.to_s.inspect} rev-parse HEAD 2>/dev/null`.strip
      sha.empty? ? nil : sha[0, 12]
    rescue StandardError
      nil
    end

    def safe_hostname
      Socket.gethostname
    rescue StandardError
      nil
    end
  end
end
