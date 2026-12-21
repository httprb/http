# frozen_string_literal: true

module HTTP
  module Features
    # Automatically decompresses response bodies
    #
    # @example Limit how large an inflated body may grow
    #   HTTP.use(auto_inflate: { max_size: 10 * 1024 * 1024 }).get(url)
    #
    class AutoInflate < Feature
      SUPPORTED_ENCODING = Set.new(%w[deflate gzip x-gzip]).freeze
      private_constant :SUPPORTED_ENCODING

      # Largest inflated body size in bytes, or nil for no limit
      #
      # @example
      #   feature.max_size # => 10485760
      #
      # @return [Integer, nil]
      # @api public
      attr_reader :max_size

      # Initializes the AutoInflate feature
      #
      # @example
      #   AutoInflate.new(max_size: 10 * 1024 * 1024)
      #
      # @param max_size [Integer, nil] largest inflated body size in bytes.
      #   Reading past it raises {HTTP::BodyTooLargeError}. A small
      #   compressed body can inflate to gigabytes, so set this when the
      #   server isn't trusted.
      # @return [AutoInflate]
      # @api public
      def initialize(max_size: nil)
        @max_size = max_size
      end

      # Wraps a response with an auto-inflating body
      #
      # @example
      #   feature.wrap_response(response)
      #
      # @param response [HTTP::Response]
      # @return [HTTP::Response]
      # @api public
      def wrap_response(response)
        return response unless supported_encoding?(response)

        Response.new(**inflated_response_options(response)) # steep:ignore
      end

      # Returns an inflating body stream for a connection
      #
      # @example
      #   feature.stream_for(connection)
      #
      # @param connection [HTTP::Connection]
      # @param encoding [Encoding] encoding to use for the inflated body
      # @return [HTTP::Response::Body]
      # @api public
      def stream_for(connection, encoding: Encoding::BINARY)
        Response::Body.new(Response::Inflater.new(connection, max_size: max_size), encoding: encoding)
      end

      private

      # Build options hash for an inflated response
      # @return [Hash]
      # @api private
      def inflated_response_options(response)
        {
          status:        response.status,
          version:       response.version,
          headers:       response.headers,
          proxy_headers: response.proxy_headers,
          connection:    response.connection,
          body:          stream_for(response.connection, encoding: response.body.encoding),
          request:       response.request
        }
      end

      # Check if the response encoding is supported
      # @api private
      def supported_encoding?(response)
        content_encoding = response.headers.get(Headers::CONTENT_ENCODING).first
        content_encoding && SUPPORTED_ENCODING.include?(content_encoding)
      end

      HTTP::Options.register_feature(:auto_inflate, self)
    end
  end
end
