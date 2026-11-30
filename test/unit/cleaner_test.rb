# frozen_string_literal: true

require "test_helper"

class CleanerTest < Minitest::Test
  FILTERS = Exceptbox::Configuration::DEFAULT_FILTERS

  def clean(value, filters = FILTERS) = Exceptbox::Cleaner.clean(value, filters)

  def test_sensitive_keys_are_filtered_at_any_depth_case_insensitively
    data = {
      "user" => { "Password" => "x", "password_confirmation" => "x", "name" => "Ada" },
      :headers => { "X-Api-Token" => "t", "Accept" => "json" },
      "cards" => [{ "card_number" => "4242", "last4" => "4242" }]
    }

    assert_equal(
      {
        "user" => { "Password" => "[FILTERED]", "password_confirmation" => "[FILTERED]", "name" => "Ada" },
        "headers" => { "X-Api-Token" => "[FILTERED]", "Accept" => "json" },
        "cards" => [{ "card_number" => "[FILTERED]", "last4" => "4242" }]
      },
      clean(data)
    )
  end

  def test_regexp_filters_are_supported
    assert_equal({ "iban_code" => "[FILTERED]", "name" => "x" }, clean({ iban_code: "PK00", name: "x" }, [/\Aiban/]))
  end

  def test_live_objects_become_strings_and_plain_values_are_kept
    object = Object.new
    def object.to_s = "#<Order 42>"

    cleaned = clean({ "order" => object, "n" => 1, "f" => 1.5, "ok" => true, "nil" => nil, "sym" => :a,
                      "time" => Time.utc(2026, 1, 2, 3, 4, 5), "nan" => Float::NAN })

    assert_equal "#<Order 42>", cleaned["order"]
    assert_equal [1, 1.5, true, nil, "a"], cleaned.values_at("n", "f", "ok", "nil", "sym")
    assert_equal "2026-01-02T03:04:05.000Z", cleaned["time"]
    assert_equal "NaN", cleaned["nan"]
  end

  def test_long_strings_are_truncated_and_invalid_utf8_is_scrubbed
    long = clean("a" * 10_000)
    assert_operator long.length, :<, 5_000
    assert long.end_with?("[truncated]")

    assert clean("bad \xff byte".b).valid_encoding?
  end

  def test_cyclic_and_deep_structures_are_cut_off
    cyclic = { "a" => 1 }
    cyclic["self"] = cyclic
    assert_equal "[RECURSION]", clean(cyclic)["self"]

    deep = (1..20).reduce("bottom") { |inner, _| { "x" => inner } }
    assert_includes JSON.generate(clean(deep)), "[DEPTH]"
  end

  def test_urls_keep_their_shape_with_secret_values_filtered
    url = "https://app.test/reset?token=abc&lang=en&Password=hunter2#step"
    assert_equal "https://app.test/reset?token=[FILTERED]&lang=en&Password=[FILTERED]#step",
                 Exceptbox::Cleaner.clean_url(url, FILTERS)
    assert_equal "https://app.test/plain", Exceptbox::Cleaner.clean_url("https://app.test/plain", FILTERS)
    assert_nil Exceptbox::Cleaner.clean_url(nil, FILTERS)
  end
end
