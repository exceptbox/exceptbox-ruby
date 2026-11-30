# frozen_string_literal: true

require "minitest/autorun"
require "json"
require "zlib"
require "logger"
require "stringio"
require "exceptbox"

# Records what would be sent instead of making HTTP requests.
module DeliveryRecorder
  def self.install!
    @batches = []
    @mutex = Mutex.new
    Exceptbox::Delivery.transport = lambda do |url, body, headers, _config|
      @mutex.synchronize { @batches << { url: url, headers: headers, payload: JSON.parse(Zlib.gunzip(body)) } }
      [202, nil]
    end
  end

  def self.batches = @batches
  def self.events = @batches.flat_map { |b| b[:payload]["events"] }
end

module ExceptboxTestHelpers
  def setup
    super
    Exceptbox.reset!
    DeliveryRecorder.install!
    @log = StringIO.new
    Exceptbox.configure do |config|
      config.api_key                = "test-api-key"
      config.release_stage          = "production"
      config.async                  = false
      config.project_root           = PROJECT_ROOT
      config.logger                 = Logger.new(@log)
      config.app_version            = "1.2.3"
      config.hostname               = "test-host"
    end
  end

  def teardown
    Exceptbox.reset!
    super
  end

  def events = DeliveryRecorder.events
  def event = events.last
  def exception_data(evt = event) = evt["exceptions"].first

  # A real raised exception, with a real backtrace pointing into this file
  def raised(klass = RuntimeError, message = "boom")
    raise klass, message
  rescue klass => e
    e
  end
end

PROJECT_ROOT = File.expand_path("..", __dir__)
