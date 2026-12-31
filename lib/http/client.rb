# frozen_string_literal: true

require "forwardable"

require "http/form_data"
require "http/retriable/performer"
require "http/options"
require "http/feature"
require "http/headers"
require "http/connection"
require "http/redirector"
require "http/request/builder"
require "http/uri"

module HTTP
  # Clients make requests and receive responses
  class Client
    extend Forwardable
    include Chainable

    # Initialize a new HTTP Client
    #
    # @example
    #   client = HTTP::Client.new(headers: {"Accept" => "application/json"})
    #
    # @param default_options [HTTP::Options, nil] existing options instance
    # @param options [Hash] keyword options (see HTTP::Options#initialize)
    # @return [HTTP::Client] a new client instance
    # @api public
    def initialize(default_options = nil, **)
      @default_options = HTTP::Options.new(default_options, **)
      @connection = nil
      @state = :clean
    end

    # Make an HTTP request
    #
    # @example
    #   client.request(:get, "https://example.com")
    #
    # @param verb [Symbol] the HTTP method
    # @param uri [#to_s] the URI to request
    # @return [HTTP::Response] the response
    # @api public
    def request(verb, uri,
                headers: nil, params: nil, form: nil, json: nil, body: nil,
                response: nil, encoding: nil, follow: nil, ssl: nil, ssl_context: nil,
                proxy: nil, nodelay: nil, features: nil, retriable: nil,
                socket_class: nil, ssl_socket_class: nil, timeout_class: nil,
                timeout_options: nil, keep_alive_timeout: nil, base_uri: nil, persistent: nil)
      opts = { headers: headers, params: params, form: form, json: json, body: body,
               response: response, encoding: encoding, follow: follow, ssl: ssl,
               ssl_context: ssl_context, proxy: proxy, nodelay: nodelay, features: features,
               retriable: retriable, socket_class: socket_class, ssl_socket_class: ssl_socket_class,
               timeout_class: timeout_class, timeout_options: timeout_options,
               keep_alive_timeout: keep_alive_timeout, base_uri: base_uri, persistent: persistent }.compact
      opts = @default_options.merge(opts)
      builder = Request::Builder.new(opts)
      req     = builder.build(verb, uri)
      res     = perform(req, opts)
      return res unless opts.follow

      Redirector.new(**opts.follow).perform(req, res) do |request, left_origin|
        perform(builder.wrap(request), opts.for_redirect(left_origin))
      end
    end

    # @!method persistent?
    #   Indicate whether the client has persistent connections
    #
    #   @example
    #     client.persistent?
    #
    #   @see Options#persistent?
    #   @return [Boolean] whenever client is persistent
    #   @api public
    def_delegator :default_options, :persistent?

    # Perform a single (no follow) HTTP request
    #
    # @example
    #   client.perform(request, options)
    #
    # @param req [HTTP::Request] the request to perform
    # @param options [HTTP::Options] request options
    # @return [HTTP::Response] the response
    # @api public
    def perform(req, options)
      if options.retriable
        perform_with_retry(req, options)
      else
        perform_once(req, options)
      end
    end

    # Close the connection and reset state
    #
    # @example
    #   client.close
    #
    # @return [void]
    # @api public
    def close
      @connection&.close
      @connection = nil
      @state = :clean
    end

    private

    # Execute a single HTTP request without retry logic
    #
    # @param req [HTTP::Request] the request to perform
    # @param options [HTTP::Options] request options
    # @return [HTTP::Response] the response
    # @api private
    def perform_once(req, options)
      res = perform_exchange(req, options)

      @connection.finish_response if res.request.verb == :head
      @state = :clean

      res
    rescue
      close
      raise
    end

    # Execute a request with retry logic
    #
    # @param req [HTTP::Request] the request to perform
    # @param options [HTTP::Options] request options
    # @return [HTTP::Response] the response
    # @api private
    def perform_with_retry(req, options)
      Retriable::Performer.new(**options.retriable).perform(self, req) do
        perform_once(req, options)
      end
    end

    # Send request over the connection, handling proxy and errors
    # @return [void]
    # @api private
    def send_request(req, options)
      notify_features(req, options)

      @connection ||= HTTP::Connection.new(req, options)

      unless @connection.failed_proxy_connect?
        @connection.send_request(req)
        @connection.read_headers!
      end
    rescue Error => e
      options.features.each_value { |feature| feature.on_error(req, e) }
      raise
    end

    # Build response and apply feature wrapping
    # @return [HTTP::Response] the wrapped response
    # @api private
    def build_wrapped_response(req, options)
      res = build_response(req, options)

      options.features.values.reverse.inject(res) do |response, feature|
        feature.wrap_response(response)
      end
    end

    # Notify features of an upcoming request attempt
    # @return [void]
    # @api private
    def notify_features(req, options)
      options.features.each_value { |feature| feature.on_request(req) }
    end

    # Execute the HTTP exchange wrapped by feature around_request hooks
    # @return [HTTP::Response] the response
    # @api private
    def perform_exchange(req, options)
      around_request(req, options) do |request|
        verify_connection!(request, options)
        @state = :dirty
        send_request(request, options)
        build_wrapped_response(request, options)
      end
    end

    # Compose around_request chains from all features
    # @return [HTTP::Response] the response
    # @api private
    def around_request(request, options, &block)
      options.features.values.reverse.reduce(block) do |inner, feature|
        ->(req) { feature.around_request(req) { |r| inner.call(r) } }
      end.call(request)
    end

    # Build a response from the current connection
    # @return [HTTP::Response] the built response
    # @api private
    def build_response(req, options)
      Response.new(
        status:        @connection.status_code,
        version:       @connection.http_version,
        headers:       @connection.headers,
        proxy_headers: @connection.proxy_response_headers,
        connection:    @connection,
        encoding:      options.encoding,
        request:       req
      ).tap { |res| @connection.pending_response = res }
    end

    # Verify the origin, and drop a connection the request can't use
    #
    # @return [void]
    # @api private
    def verify_connection!(req, options)
      verify_origin!(req.uri)

      # We re-create the connection object because we want to let prior requests
      # lazily load the body as long as possible, and this mimics prior functionality.
      return close if @connection && (!@connection.keep_alive? || @connection.expired?)

      # If we get into a bad state (eg, Timeout.timeout ensure being killed)
      # close the connection to prevent potential for mixed responses.
      return close if @state == :dirty

      close_incompatible_connection(req, options)
    end

    # Verify a persistent client isn't used for another origin
    #
    # @return [void]
    # @api private
    def verify_origin!(uri)
      return if !default_options.persistent? || uri.origin == default_options.persistent

      raise StateError, "Persistence is enabled for #{default_options.persistent}, but we got #{uri.origin}"
    end

    # Close the connection if its TLS or proxy settings don't fit the request
    #
    # The pending response is flushed first, so that its body stays readable.
    #
    # @return [void]
    # @api private
    def close_incompatible_connection(req, options)
      return if @connection.nil? || @connection.compatible_with?(req, options)

      @connection.flush
      close
    end
  end
end
