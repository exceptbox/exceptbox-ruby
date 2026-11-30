# frozen_string_literal: true

require "test_helper"
require "socket"

# Real HTTP against a tiny local server: checks what actually goes over the wire.
class DeliveryTest < Minitest::Test
  include ExceptboxTestHelpers

  def setup
    super
    Exceptbox::Delivery.reset! # real Net::HTTP transport
    @requests = Queue.new
    @responses = Queue.new
    @server = TCPServer.new("127.0.0.1", 0)
    @thread = Thread.new { serve }
    Exceptbox.configuration.endpoint = "http://127.0.0.1:#{@server.addr[1]}/"
  end

  def teardown
    @thread.kill
    @server.close
    super
  end

  def test_events_are_posted_gzipped_with_the_api_key
    @responses << [202, {}]
    assert Exceptbox.notify(raised(RuntimeError, "over the wire"))

    request = @requests.pop
    assert_equal "POST /v1/events HTTP/1.1", request[:line]
    assert_equal "test-api-key", request[:headers]["exceptbox-api-key"]
    assert_equal "gzip", request[:headers]["content-encoding"]
    assert_equal "application/json", request[:headers]["content-type"]
    assert_match %r{\Aexceptbox-ruby/}, request[:headers]["user-agent"]

    payload = JSON.parse(Zlib.gunzip(request[:body]))
    assert_equal "over the wire", payload["events"][0]["exceptions"][0]["message"]
  end

  def test_a_rate_limited_response_pauses_delivery
    @responses << [429, { "Retry-After" => "120" }]
    Exceptbox.notify(raised)
    @requests.pop

    Exceptbox.notify(raised) # dropped locally while backing off
    sleep 0.1
    assert_equal 0, @requests.size
    assert_includes @log.string, "Rate limited, pausing delivery for 120s"
  end

  def test_an_invalid_api_key_is_logged
    @responses << [401, {}]
    Exceptbox.notify(raised)
    @requests.pop
    assert_includes @log.string, "invalid or revoked API key"
  end

  def test_an_unreachable_server_is_logged_not_raised
    Exceptbox.configuration.endpoint = "http://127.0.0.1:1"
    Exceptbox.configuration.timeout = 1
    assert Exceptbox.notify(raised)
    assert_includes @log.string, "Failed to send 1 event(s)"
  end

  private

  def serve
    loop do
      client = @server.accept
      line = client.gets.to_s.strip
      headers = {}
      while (header = client.gets) && header != "\r\n"
        key, value = header.split(":", 2)
        headers[key.downcase] = value.strip
      end
      body = client.read(headers["content-length"].to_i)
      @requests << { line: line, headers: headers, body: body }

      status, extra = @responses.pop
      extra_headers = extra.map { |k, v| "#{k}: #{v}\r\n" }.join
      client.write("HTTP/1.1 #{status} OK\r\nContent-Length: 0\r\n#{extra_headers}Connection: close\r\n\r\n")
      client.close
    end
  rescue IOError, Errno::EBADF
    nil
  end
end
