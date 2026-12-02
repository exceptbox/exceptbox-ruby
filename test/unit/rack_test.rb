# frozen_string_literal: true

require "test_helper"
require "rack"
require "rack/mock"

class RackTest < Minitest::Test
  include ExceptboxTestHelpers

  def app(&block)
    Exceptbox::Integrations::Rack.new(block)
  end

  def request(app, path, env = {})
    Rack::MockRequest.env_for(path, env).then { |e| [e, app.call(e)] }
  end

  def test_a_request_reraises_its_own_error_even_if_reporting_overflows
    Exceptbox.configuration.before_notify { raise SystemStackError, "stack level too deep" }
    failing = app { |_env| raise ArgumentError, "bad order" }
    assert_raises(ArgumentError) { failing.call(Rack::MockRequest.env_for("/orders")) }
  end

  def test_an_exception_in_a_request_is_sent_with_filtered_request_details_and_reraised
    failing = app do |_env|
      Exceptbox.set_user(id: 9, email: "u@example.com")
      Exceptbox.leave_breadcrumb("Loaded order")
      raise ArgumentError, "bad order"
    end

    env = Rack::MockRequest.env_for(
      "https://shop.test/orders/1?token=abc&page=2",
      method: "POST",
      params: { "password" => "hunter2", "qty" => "3" },
      "HTTP_AUTHORIZATION" => "Bearer secret",
      "HTTP_COOKIE" => "session=abc",
      "HTTP_X_API_TOKEN" => "t",
      "HTTP_USER_AGENT" => "Safari",
      "HTTP_REFERER" => "https://shop.test/cart?coupon=X&session_id=1",
      "HTTP_X_FORWARDED_FOR" => "203.0.113.9, 10.0.0.1"
    )
    assert_raises(ArgumentError) { failing.call(env) }

    assert_equal 1, events.size
    assert_equal "error", event["severity"]
    assert_equal false, event["handled"]
    assert_equal "request", event["source"]

    req = event["request"]
    assert_equal "https://shop.test/orders/1?token=[FILTERED]&page=2", req["url"]
    assert_equal "POST", req["http_method"]
    assert_equal({ "token" => "[FILTERED]", "page" => "2", "password" => "[FILTERED]", "qty" => "3" }, req["params"])
    assert_equal "Safari", req["headers"]["User-Agent"]
    assert_equal "[FILTERED]", req["headers"]["X-Api-Token"]
    refute req["headers"].key?("Authorization")
    refute req["headers"].key?("Cookie")
    assert_equal "203.0.113.9", req["client_ip"]
    assert_equal "https://shop.test/cart?coupon=X&session_id=[FILTERED]", req["referer"]

    assert_equal 9, event["user"]["id"]
    assert_equal ["Loaded order"], event["breadcrumbs"].map { |c| c["name"] }
  end

  def test_the_user_can_come_from_the_current_user_resolver
    Exceptbox.configuration.current_user = ->(env) { { id: env["HTTP_X_USER"] } }
    failing = app { |_env| raise "x" }

    assert_raises(RuntimeError) { failing.call(Rack::MockRequest.env_for("/", "HTTP_X_USER" => "42")) }
    assert_equal({ "id" => "42" }, event["user"])
  end

  def test_context_does_not_leak_into_the_next_request
    first = app do |_env|
      Exceptbox.set_user(id: 1)
      Exceptbox.add_metadata(:a, b: 1)
      [200, {}, ["ok"]]
    end
    first.call(Rack::MockRequest.env_for("/"))

    failing = app { |_env| raise "second" }
    assert_raises(RuntimeError) { failing.call(Rack::MockRequest.env_for("/")) }

    refute event.key?("user")
    refute event.key?("metadata")
  end

  def test_successful_requests_send_nothing_and_signals_are_not_reported
    app { |_env| [200, {}, ["ok"]] }.call(Rack::MockRequest.env_for("/"))
    assert_raises(SignalException) { app { |_env| raise SignalException, "TERM" }.call(Rack::MockRequest.env_for("/")) }
    assert_empty events
  end

  def test_errors_rendered_by_the_framework_are_still_reported
    sinatra_like = app do |env|
      env["sinatra.error"] = KeyError.new("rendered as 500")
      [500, {}, ["oops"]]
    end
    sinatra_like.call(Rack::MockRequest.env_for("/"))

    assert_equal "KeyError", exception_data["error_class"]
  end
end
