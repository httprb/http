# frozen_string_literal: true

module HTTP
  class Headers
    # Normalizes HTTP header names to canonical form
    class Normalizer
      # Matches valid header field name according to RFC.
      # @see http://tools.ietf.org/html/rfc7230#section-3.2
      COMPLIANT_NAME_RE = /\A[A-Za-z0-9!#$%&'*+\-.^_`|~]+\z/

      # Pattern matching header name part separators (hyphens and underscores)
      NAME_PARTS_SEPARATOR_RE = /[-_]/

      # Thread-local cache key for normalized header names
      CACHE_KEY = :http_headers_normalizer_cache

      # Most distinct names the cache holds before it is emptied
      #
      # Header names come from servers, so an unbounded cache would let a
      # server grow memory without limit by sending fresh names each time.
      MAX_CACHE_SIZE = 1_000

      # Longest name, in bytes, that the cache keeps
      #
      # Standard header names are at most about 40 bytes, so 64 caches every
      # name a client sees in practice. Longer names are normalized on each
      # call instead, which keeps the cache under about 128 KB per thread
      # (each entry holds a name and its normalized form, neither longer than
      # this) however long the names a server sends.
      MAX_CACHED_NAME_BYTESIZE = 64

      # Normalizes a header name to canonical form
      #
      # @example
      #   normalizer.call("content-type")
      #
      # @return [String]
      # @api public
      def call(name)
        name = name.to_s
        return normalize_header(name) if name.bytesize > MAX_CACHED_NAME_BYTESIZE

        cache = (Thread.current[CACHE_KEY] ||= {})
        value = cache.fetch(name) do
          # The cache grows one name at a time, so it is full exactly when
          # its size reaches the limit
          case cache.size
          when MAX_CACHE_SIZE then cache.clear
          end
          cache[name] = normalize_header(name)
        end

        value.dup
      end

      private

      # Transforms name to canonical HTTP header capitalization
      #
      # @param [String] name
      # @raise [HeaderError] if normalized name does not
      #   match {COMPLIANT_NAME_RE}
      # @return [String] canonical HTTP header name
      # @api private
      def normalize_header(name)
        normalized = name.split(NAME_PARTS_SEPARATOR_RE).each(&:capitalize!).join("-")

        return normalized if COMPLIANT_NAME_RE.match?(normalized)

        raise HeaderError, "Invalid HTTP header field name: #{name.inspect}"
      end
    end
  end
end
