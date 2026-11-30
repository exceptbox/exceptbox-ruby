# frozen_string_literal: true

require "json"

module Exceptbox
  # Makes any data safe to send:
  #   - values of sensitive keys become "[FILTERED]"
  #   - live objects become strings (never serializes whole records)
  #   - long strings are truncated, deep or cyclic structures are cut off
  module Cleaner
    FILTERED  = "[FILTERED]"
    MAX_DEPTH = 8
    MAX_STRING = 4_096
    MAX_ITEMS  = 200

    QUERY_PAIR = /([^&;=]+)=([^&;#]*)/

    module_function

    def clean(value, filters, depth = 0, seen = {})
      return "[DEPTH]" if depth > MAX_DEPTH

      case value
      when Hash
        return "[RECURSION]" if seen[value.object_id]

        seen[value.object_id] = true
        out = value.first(MAX_ITEMS).each_with_object({}) do |(key, val), hash|
          key = key.to_s
          hash[key] = filtered_key?(key, filters) ? FILTERED : clean(val, filters, depth + 1, seen)
        end
        seen.delete(value.object_id)
        out
      when Array
        return "[RECURSION]" if seen[value.object_id]

        seen[value.object_id] = true
        out = value.first(MAX_ITEMS).map { |val| clean(val, filters, depth + 1, seen) }
        seen.delete(value.object_id)
        out
      when String then truncate(value.dup.force_encoding(Encoding::UTF_8).scrub)
      when Symbol then value.to_s
      when Numeric, true, false, nil then value.is_a?(Float) && !value.finite? ? value.to_s : value
      when Time then value.utc.iso8601(3)
      else
        value.respond_to?(:iso8601) ? value.iso8601 : truncate(safe_to_s(value))
      end
    end

    def filtered_key?(key, filters)
      down = key.downcase
      Array(filters).any? do |filter|
        filter.is_a?(Regexp) ? filter.match?(key) : down.include?(filter.to_s.downcase)
      end
    end

    # "/reset?token=abc&lang=en" -> "/reset?token=[FILTERED]&lang=en"
    def clean_url(url, filters)
      return url if url.nil? || !url.include?("?")

      base, rest = url.split("?", 2)
      query, fragment = rest.split("#", 2)
      query = query.gsub(QUERY_PAIR) { filtered_key?(Regexp.last_match(1), filters) ? "#{Regexp.last_match(1)}=#{FILTERED}" : Regexp.last_match(0) }
      fragment ? "#{base}?#{query}##{fragment}" : "#{base}?#{query}"
    rescue StandardError
      url.to_s.split("?", 2).first
    end

    def truncate(string)
      string.length > MAX_STRING ? "#{string[0, MAX_STRING]}…[truncated]" : string
    end

    def safe_to_s(value)
      value.to_s
    rescue StandardError
      "[#{value.class}]"
    end
  end
end
