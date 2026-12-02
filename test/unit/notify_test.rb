# frozen_string_literal: true

require "test_helper"

class NotifyTest < Minitest::Test
  include ExceptboxTestHelpers

  def test_a_rescued_exception_is_sent_as_a_handled_warning_with_full_details
    assert Exceptbox.notify(raised(ArgumentError, "bad amount"))

    assert_equal 1, events.size
    assert_equal "ArgumentError", exception_data["error_class"]
    assert_equal "bad amount", exception_data["message"]
    assert_equal "warning", event["severity"]
    assert_equal true, event["handled"]
    assert_equal "notify", event["source"]
    assert_equal({ "release_stage" => "production", "version" => "1.2.3" }, event["app"])
    assert_equal "test-host", event["device"]["hostname"]
    assert_equal RUBY_VERSION, event["device"]["runtime_versions"]["ruby"]
    assert_match(/\A\d{4}-\d\d-\d\dT/, event["timestamp"])

    batch = DeliveryRecorder.batches.last
    assert_equal "https://api.exceptbox.com/v1/events", batch[:url]
    assert_equal "test-api-key", batch[:headers]["Exceptbox-Api-Key"]
    assert_equal 1, batch[:payload]["payload_version"]
    assert_equal "exceptbox-ruby", batch[:payload]["notifier"]["name"]
  end

  def test_the_stack_trace_points_at_project_code
    Exceptbox.notify(raised)
    project = exception_data["stacktrace"].select { |f| f["in_project"] }

    # raised where `raised` raises, called from this test
    assert_equal "test/test_helper.rb", project[0]["file"]
    assert_includes project[0]["method"], "raised"
    assert_includes project[0]["code"][project[0]["line"].to_s], "raise klass, message"
    assert_equal "test/unit/notify_test.rb", project[1]["file"]
  end

  # Reporting a plain message, without an exception
  def test_a_message_can_be_reported_and_points_at_the_caller
    Exceptbox.notify("Payment provider timed out")

    assert_equal "RuntimeError", exception_data["error_class"]
    assert_equal "Payment provider timed out", exception_data["message"]
    top = exception_data["stacktrace"].first
    assert_equal "test/unit/notify_test.rb", top["file"]
    assert top["in_project"]
  end

  def test_severity_handled_and_context_can_be_set
    Exceptbox.notify(raised, severity: "info", handled: false, context: "Billing#charge")

    assert_equal "info", event["severity"]
    assert_equal false, event["handled"]
    assert_equal "Billing#charge", event["context"]
  end

  def test_an_unknown_severity_falls_back_to_error
    Exceptbox.notify(raised, severity: "catastrophic")
    assert_equal "error", event["severity"]
  end

  def test_causes_are_sent_outermost_first
    error = begin
      begin
        raise KeyError, "missing setting"
      rescue KeyError
        raise RuntimeError, "could not boot"
      end
    rescue RuntimeError => e
      e
    end

    Exceptbox.notify(error)

    assert_equal %w[RuntimeError KeyError], event["exceptions"].map { |ex| ex["error_class"] }
  end

  def test_nothing_is_sent_without_an_api_key
    Exceptbox.configuration.api_key = " "
    refute Exceptbox.notify(raised)
    assert_empty events
  end

  def test_nothing_is_sent_from_a_stage_that_is_not_enabled
    Exceptbox.configuration.release_stage = "development"
    refute Exceptbox.notify(raised)

    Exceptbox.configuration.enabled_release_stages = nil # every stage
    assert Exceptbox.notify(raised)
  end

  def test_ignored_classes_and_their_subclasses_are_not_sent
    Exceptbox.configuration.ignore_classes = ["ArgumentError"]
    custom = Class.new(ArgumentError)

    refute Exceptbox.notify(raised(ArgumentError))
    refute Exceptbox.notify(raised(custom))
    assert Exceptbox.notify(raised(KeyError))
  end

  def test_request_only_ignored_classes_are_sent_from_jobs_but_not_requests
    not_found = Class.new(StandardError)
    Exceptbox.configuration.ignore_request_classes = [not_found.name || stub_name(not_found)]

    refute Exceptbox.notify(raised(not_found), source: "request")
    refute Exceptbox.notify(raised(not_found), source: "application.action_dispatch")
    assert Exceptbox.notify(raised(not_found), source: "job")
  end

  def test_the_same_exception_is_sent_once
    error = raised
    assert Exceptbox.notify(error)
    refute Exceptbox.notify(error)
    assert_equal 1, events.size
  end

  def test_the_block_can_change_or_drop_the_event
    Exceptbox.notify(raised) do |evt|
      evt.severity = "info"
      evt.grouping_hash = "custom-group"
      evt.add_metadata(:order, id: 42, total: 9.5)
      evt.add_metadata(:order, :currency, "SAR")
    end

    assert_equal "info", event["severity"]
    assert_equal "custom-group", event["grouping_hash"]
    assert_equal({ "id" => 42, "total" => 9.5, "currency" => "SAR" }, event["metadata"]["order"])

    refute Exceptbox.notify(raised) { |evt| evt.ignore! }
    assert_equal 1, events.size
  end

  def test_before_notify_callbacks_can_change_drop_and_never_break_reporting
    Exceptbox.configuration.before_notify { |evt| evt.add_metadata(:deploy, region: "me-central") }
    Exceptbox.configuration.before_notify { |evt| false if evt.exception.message == "drop me" }
    Exceptbox.configuration.before_notify ->(_evt) { raise "buggy callback" }

    assert Exceptbox.notify(raised(RuntimeError, "keep me"))
    assert_equal "me-central", event["metadata"]["deploy"]["region"]

    refute Exceptbox.notify(raised(RuntimeError, "drop me"))
    assert_equal 1, events.size
    assert_includes @log.string, "before_notify callback failed"
  end

  def test_user_metadata_and_breadcrumbs_from_the_current_context_are_attached
    Exceptbox.set_user(Struct.new(:id, :email, :first_name, :last_name).new(7, "ada@example.com", "Ada", "Lovelace"))
    Exceptbox.add_metadata(:account, plan: "pro")
    Exceptbox.set_context("Checkout#create")
    Exceptbox.leave_breadcrumb("Loaded cart", { items: 3 })
    Exceptbox.leave_breadcrumb("Charged card", { password: "nope" }, type: "log")

    Exceptbox.notify(raised)

    assert_equal({ "id" => 7, "email" => "ada@example.com", "name" => "Ada Lovelace" }, event["user"])
    assert_equal({ "plan" => "pro" }, event["metadata"]["account"])
    assert_equal "Checkout#create", event["context"]
    assert_equal ["Loaded cart", "Charged card"], event["breadcrumbs"].map { |c| c["name"] }
    assert_equal %w[manual log], event["breadcrumbs"].map { |c| c["type"] }
    assert_equal "[FILTERED]", event["breadcrumbs"].last["metadata"]["password"]
  end

  def test_user_can_be_a_hash_and_only_safe_fields_are_kept
    Exceptbox.set_user(id: 1, email: "a@b.c", name: "A", password_digest: "x")
    Exceptbox.notify(raised)
    assert_equal({ "id" => 1, "email" => "a@b.c", "name" => "A" }, event["user"])
  end

  def test_breadcrumbs_are_capped
    Exceptbox.configuration.max_breadcrumbs = 3
    5.times { |i| Exceptbox.leave_breadcrumb("step #{i}") }
    Exceptbox.notify(raised)
    assert_equal ["step 2", "step 3", "step 4"], event["breadcrumbs"].map { |c| c["name"] }
  end

  def test_metadata_is_filtered
    Exceptbox.notify(raised, metadata: { payment: { card_number: "4242", api_key: "k", amount: 10 } })
    assert_equal({ "card_number" => "[FILTERED]", "api_key" => "[FILTERED]", "amount" => 10 }, event["metadata"]["payment"])
  end

  def test_notify_never_raises
    Exceptbox::Delivery.transport = ->(*) { raise IOError, "network down" }
    assert_nil Exceptbox::Delivery.deliver([{ "a" => 1 }], Exceptbox.configuration)
    assert Exceptbox.notify(raised) # accepted; the failure is only logged
    assert_includes @log.string, "network down"

    refute Exceptbox.notify("x") { raise "broken block" }
    refute Exceptbox.notify(nil)
    refute Exceptbox.notify(42)
  end

  def test_notify_never_raises_even_a_stack_overflow_or_out_of_memory
    Exceptbox::Delivery.transport = ->(*) { raise SystemStackError, "stack level too deep" }
    assert Exceptbox.notify(raised) # delivery failed, logged, contained
    assert_includes @log.string, "stack level too deep"

    [SystemStackError, NoMemoryError, LoadError].each do |klass|
      Exceptbox.configuration.before_notify_callbacks.clear
      Exceptbox.configuration.before_notify { raise klass, "broken in #{klass}" }
      refute Exceptbox.notify(raised), klass.name
      assert_includes @log.string, "broken in #{klass}"
    end
  end

  def test_async_delivery_survives_a_stack_overflow_while_sending
    Exceptbox.configuration.async = true
    calls = 0
    Exceptbox::Delivery.transport = lambda do |*|
      calls += 1
      raise SystemStackError, "stack level too deep" if calls == 1

      [202, nil]
    end

    Exceptbox.notify(raised(RuntimeError, "first"))
    Exceptbox.flush
    Exceptbox.notify(raised(RuntimeError, "second"))
    Exceptbox.flush
    assert_equal 2, calls # the delivery thread kept working
  end

  def test_async_delivery_batches_events_on_a_background_thread
    Exceptbox.configuration.async = true
    Exceptbox.configuration.batch_size = 10
    gate = Queue.new
    original = Exceptbox::Delivery.transport
    Exceptbox::Delivery.transport = lambda do |*args|
      gate.pop # hold the first request so the rest queue up
      original.call(*args)
    end

    12.times { |i| assert Exceptbox.notify(raised(RuntimeError, "error #{i}")) }
    3.times { gate << :go }
    Exceptbox.flush(timeout: 2)

    assert_equal 12, events.size
    assert_operator DeliveryRecorder.batches.size, :<=, 3
    assert_operator DeliveryRecorder.batches.map { |b| b[:payload]["events"].size }.max, :<=, 10
  end

  # At exit, flush must not return while the last event is still being sent
  def test_flush_waits_for_an_event_that_is_being_sent
    Exceptbox.configuration.async = true
    taken = Queue.new
    original = Exceptbox::Delivery.transport
    Exceptbox::Delivery.transport = lambda do |*args|
      taken << true
      sleep 0.2 # a slow network request
      original.call(*args)
    end

    Exceptbox.notify(raised)
    taken.pop # the thread has taken the event off the queue
    Exceptbox.flush(timeout: 2)

    assert_equal 1, events.size
  end

  def test_reset_stops_the_delivery_thread
    Exceptbox.configuration.async = true
    Exceptbox.notify(raised)
    Exceptbox.flush(timeout: 2)
    Exceptbox.reset!
    sleep 0.05

    refute Thread.list.any? { |t| t.name == "exceptbox-delivery" && t.alive? }
  end

  def test_async_queue_drops_events_when_full
    Exceptbox.configuration.async = true
    Exceptbox.configuration.max_queue_size = 2
    Exceptbox::Delivery.transport = ->(*) { sleep 0.2; [202, nil] }

    results = Array.new(6) { |i| Exceptbox.notify(raised(RuntimeError, "storm #{i}")) }

    assert_includes results, false
    assert_includes @log.string, "Queue full"
  end

  private

  def stub_name(klass)
    Object.const_set(:"TempNotFound#{klass.object_id}", klass).name
  end
end
