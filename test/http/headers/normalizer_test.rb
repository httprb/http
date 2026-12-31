# frozen_string_literal: true

require "test_helper"

class HTTPHeadersNormalizerTest < Minitest::Test
  cover "HTTP::Headers::Normalizer*"

  def normalizer
    @normalizer ||= HTTP::Headers::Normalizer.new
  end

  def setup
    super
    Thread.current[HTTP::Headers::Normalizer::CACHE_KEY] = nil
  end

  def test_call_normalizes_the_header
    assert_equal "Content-Type", normalizer.call("content_type")
  end

  def test_call_returns_a_non_frozen_string
    refute_predicate normalizer.call("content_type"), :frozen?
  end

  def test_call_returns_mutable_strings
    normalized_headers = Array.new(3) { normalizer.call("content_type") }

    # All values should be equal
    assert_equal 1, normalized_headers.uniq.size
    # Each should be a distinct object
    assert_equal normalized_headers.size, normalized_headers.map(&:object_id).uniq.size
    # None should be frozen
    assert normalized_headers.none?(&:frozen?)
  end

  if RUBY_ENGINE == "ruby"
    def test_call_allocates_minimal_memory_for_normalization_of_the_same_header
      normalizer.call("accept") # Ensure normalizer is pre-allocated

      # On first call it is expected to allocate during normalization
      assert_allocations(Array: 1, MatchData: 1, String: 6) do
        normalizer.call("content_type")
      end

      # On subsequent call it is expected to only allocate copy of a cached string
      assert_allocations(Array: 0, MatchData: 0, String: 1) do
        normalizer.call("content_type")
      end
    end
  end

  def test_call_calls_to_s_on_the_name_argument
    name = fake(to_s: "content_type")

    assert_equal "Content-Type", normalizer.call(name)
  end

  def test_call_caches_the_normalized_value_and_reuses_it
    first  = normalizer.call("content_type")
    second = normalizer.call("content_type")

    assert_equal first, second
  end

  def test_call_passes_through_names_already_in_canonical_form
    assert_equal "Content-Type", normalizer.call("Content-Type")
  end

  def test_call_normalizes_underscore_separated_names
    assert_equal "Content-Type", normalizer.call("content_type")
  end

  def test_call_normalizes_dash_separated_names
    assert_equal "Content-Type", normalizer.call("content-type")
  end

  def test_call_raises_header_error_for_invalid_header_names
    err = assert_raises(HTTP::HeaderError) { normalizer.call("invalid header") }
    assert_includes err.message, "invalid header"
  end

  def test_call_includes_inspect_formatted_name_in_invalid_header_error
    err = assert_raises(HTTP::HeaderError) { normalizer.call("invalid header") }
    assert_includes err.message, '"invalid header"'
  end

  def test_call_normalizes_a_long_name_without_caching_it
    tail = "a" * 99
    result = normalizer.call("x-a#{tail}")

    assert_equal "X-A#{tail}", result
    refute_predicate result, :frozen?
    assert_nil Thread.current[HTTP::Headers::Normalizer::CACHE_KEY]
  end

  def test_call_caches_a_name_of_exactly_the_byte_limit
    name = "x" * HTTP::Headers::Normalizer::MAX_CACHED_NAME_BYTESIZE
    normalizer.call(name)

    assert_equal({ name => name.capitalize }, Thread.current[HTTP::Headers::Normalizer::CACHE_KEY])
  end

  def test_call_does_not_cache_a_name_one_byte_over_the_limit
    normalizer.call("x")
    normalizer.call("x" * (HTTP::Headers::Normalizer::MAX_CACHED_NAME_BYTESIZE + 1))

    assert_equal({ "x" => "X" }, Thread.current[HTTP::Headers::Normalizer::CACHE_KEY])
  end

  # 900 distinct 100 KB names used to leave about 180 MB in the cache
  # (GHSA-ph5j-43wj-rccx). The cache must stay well under 1 MB.
  def test_call_bounds_the_cache_size_in_bytes
    cache_key = HTTP::Headers::Normalizer::CACHE_KEY
    long_tail = "a" * 100_000
    normalizer.call("Accept")
    900.times { |i| normalizer.call("X-#{i}-#{long_tail}") }

    assert_operator Thread.current[cache_key].sum { |k, v| k.bytesize + v.bytesize }, :<, 1_000_000
  end

  def test_call_bounds_the_cache_size
    cache_key = HTTP::Headers::Normalizer::CACHE_KEY
    max = HTTP::Headers::Normalizer::MAX_CACHE_SIZE
    Thread.current[cache_key] = nil
    (max * 3).times { |i| normalizer.call("X-H#{i}") }

    assert_operator Thread.current[cache_key].size, :<=, max
  ensure
    Thread.current[cache_key] = nil
  end

  def test_call_empties_a_full_cache_before_adding_a_new_name
    cache_key = HTTP::Headers::Normalizer::CACHE_KEY
    max = HTTP::Headers::Normalizer::MAX_CACHE_SIZE
    Thread.current[cache_key] = nil
    max.times { |i| normalizer.call("X-H#{i}") }
    normalizer.call("X-New")

    assert_equal({ "X-New" => "X-New" }, Thread.current[cache_key])
  ensure
    Thread.current[cache_key] = nil
  end

  def test_call_keeps_a_full_cache_when_the_name_is_already_cached
    cache_key = HTTP::Headers::Normalizer::CACHE_KEY
    max = HTTP::Headers::Normalizer::MAX_CACHE_SIZE
    Thread.current[cache_key] = nil
    max.times { |i| normalizer.call("X-H#{i}") }
    normalizer.call("X-H0")

    assert_equal max, Thread.current[cache_key].size
  ensure
    Thread.current[cache_key] = nil
  end

  def test_call_keeps_caching_below_the_limit
    cache_key = HTTP::Headers::Normalizer::CACHE_KEY
    max = HTTP::Headers::Normalizer::MAX_CACHE_SIZE
    Thread.current[cache_key] = nil
    (max - 1).times { |i| normalizer.call("X-H#{i}") }
    normalizer.call("X-New")

    assert_equal max, Thread.current[cache_key].size
  ensure
    Thread.current[cache_key] = nil
  end

  def test_call_freezes_cached_value_internally_but_returns_a_dup
    result = normalizer.call("accept")

    refute_predicate result, :frozen?
    assert_equal "Accept", result
  end
end
