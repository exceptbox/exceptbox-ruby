# frozen_string_literal: true

require "test_helper"
require "exceptbox/integrations/sidekiq"
require "socket"
require "rbconfig"

class IntegrationsTest < Minitest::Test
  include ExceptboxTestHelpers

  # --- Sidekiq (tested without Sidekiq installed: it's a plain middleware) ---

  def test_a_failing_sidekiq_job_is_sent_with_job_details_and_reraised
    middleware = Exceptbox::Integrations::Sidekiq.new
    job = { "class" => "ActiveJob::QueueAdapters::SidekiqAdapter::JobWrapper", "wrapped" => "InvoiceJob",
            "jid" => "abc123", "retry_count" => 2, "retry" => true, "args" => [{ "api_token" => "t", "id" => 9 }] }

    assert_raises(KeyError) do
      middleware.call(Object.new, job, "billing") { raise KeyError, "no invoice" }
    end

    assert_equal "sidekiq", event["source"]
    assert_equal "InvoiceJob", event["context"]
    assert_equal({ "class" => "InvoiceJob", "id" => "abc123", "queue" => "billing", "attempt" => 3, "retry" => true,
                   "arguments" => [{ "api_token" => "[FILTERED]", "id" => 9 }] }, event["job"])
  end

  def test_sidekiq_job_context_does_not_leak
    Exceptbox.set_user(id: 1)
    middleware = Exceptbox::Integrations::Sidekiq.new
    middleware.call(Object.new, { "class" => "OkJob" }, "default") { Exceptbox.set_user(id: 99) }

    Exceptbox.notify(raised)
    assert_equal 1, event["user"]["id"] # the surrounding context is restored
    refute event.key?("job")
  end

  # --- Crash reporting at exit ---------------------------------------------------

  def test_the_exception_that_ends_the_process_is_sent
    Exceptbox.configuration.async = true # sent synchronously anyway: the process is ending
    Exceptbox::Integrations::AtExit.report(raised(RuntimeError, "rake task crashed"))

    assert_equal 1, events.size
    assert_equal "process", event["source"]
    assert_equal false, event["handled"]
    assert Exceptbox.configuration.async # restored
  end

  def test_normal_exits_and_signals_are_not_sent
    Exceptbox::Integrations::AtExit.report(nil)
    Exceptbox::Integrations::AtExit.report(SystemExit.new(1))
    Exceptbox::Integrations::AtExit.report(SignalException.new("INT"))
    assert_empty events

    Exceptbox.configuration.report_crashes = false
    Exceptbox::Integrations::AtExit.report(raised)
    assert_empty events
  end

  # End to end: a real script crashes and its exception reaches the server.
  def test_a_crashing_script_reports_before_exiting
    status, payloads = run_with_server(<<~RUBY)
      Exceptbox::Integrations::AtExit.install!
      raise ArgumentError, "script crashed"
    RUBY

    refute status.success?
    assert_equal 1, payloads.size
    exception = payloads[0]["events"][0]["exceptions"][0]
    assert_equal "ArgumentError", exception["error_class"]
    assert_equal "script crashed", exception["message"]
  end

  # Rake rescues the exception and exits, so at_exit alone never sees it.
  def test_a_failing_rake_task_is_sent_once_with_the_task_as_context
    status, payloads = run_rake("db:down[s3cret]", 'raise "task crashed"')

    assert_equal 1, status.exitstatus
    assert_equal 1, payloads.size
    event = payloads[0]["events"][0]
    assert_equal "RuntimeError", event["exceptions"][0]["error_class"]
    assert_equal "task crashed", event["exceptions"][0]["message"]
    assert_equal "db:down", event["context"] # without the arguments
    assert_equal "process", event["source"]
    assert_equal false, event["handled"]
  end

  def test_a_rake_task_that_exits_or_succeeds_is_not_sent
    status, payloads = run_rake("db:down", "exit 3")
    assert_equal 3, status.exitstatus
    assert_empty payloads

    status, payloads = run_rake("db:down", "nil")
    assert status.success?
    assert_empty payloads
  end

  def test_a_failing_rake_task_is_not_sent_when_report_crashes_is_off
    status, payloads = run_rake("db:down", 'Exceptbox.configuration.report_crashes = false; raise "task crashed"')
    assert_equal 1, status.exitstatus
    assert_empty payloads
  end

  private

  # Runs a real Rake application whose db:down task has the given body.
  def run_rake(task, body)
    run_with_server(<<~RUBY)
      require "rake"
      Exceptbox::Integrations::AtExit.install!
      Rake.application.init("rake", [#{task.inspect}])
      Rake::Task.define_task("db:down", [:arg]) { #{body} }
      Rake.application.standard_exception_handling { Rake.application.top_level }
    RUBY
  end

  # Runs the script in its own process, with Exceptbox sending to a local
  # server. Returns the process status and the payloads received.
  def run_with_server(script)
    server = TCPServer.new("127.0.0.1", 0)
    received = Queue.new
    thread = Thread.new do
      loop do
        client = server.accept
        headers = {}
        client.gets
        while (line = client.gets) && line != "\r\n"
          key, value = line.split(":", 2)
          headers[key.downcase] = value.strip
        end
        received << JSON.parse(Zlib.gunzip(client.read(headers["content-length"].to_i)))
        client.write("HTTP/1.1 202 Accepted\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
        client.close
      end
    end

    _out, status = run_ruby(<<~RUBY + script)
      require "exceptbox"
      Exceptbox.configure do |c|
        c.api_key = "k"; c.endpoint = "http://127.0.0.1:#{server.addr[1]}"; c.enabled_release_stages = nil
        c.logger = nil
      end
    RUBY
    [status, Array.new(received.size) { received.pop }]
  ensure
    thread&.kill
    server&.close
  end

  def run_ruby(script)
    require "open3"
    Open3.capture2e(RbConfig.ruby, "-I", File.expand_path("../../lib", __dir__), "-e", script)
  end
end
