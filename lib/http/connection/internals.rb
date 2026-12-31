# frozen_string_literal: true

module HTTP
  class Connection
    # Internal private methods for Connection
    module Internals
      private

      # Flush the pending response body so the connection can be reused
      # @return [void]
      # @api private
      def flush_pending_response
        response = @pending_response
        unless response.respond_to?(:flush)
          close
          return
        end

        flush_or_close_response(response)
      rescue
        close
      end

      # Flush the response or close if the body exceeds the size limit
      # @param response [HTTP::Response] the response to flush
      # @return [void]
      # @api private
      def flush_or_close_response(response)
        content_length = response.content_length
        if content_length && content_length > MAX_FLUSH_SIZE
          close
        else
          response.flush
        end
      end

      # Connect socket and set up proxy/TLS
      # @param (see Connection#initialize)
      # @return [void]
      # @api private
      def connect_socket(req, options)
        remember_settings(req, options)
        @socket = options.timeout_class.new(**options.timeout_options)
        @socket.connect(options.socket_class, req.socket_host, req.socket_port, nodelay: options.nodelay)

        send_proxy_connect_request(req)
        start_tls(req, options)
        reset_timer
      end

      # Remember the settings that only take effect while connecting
      #
      # @param (see Connection#initialize)
      # @return [void]
      # @api private
      def remember_settings(req, options)
        @proxy_settings   = settings_copy(req.proxy)
        @tls_settings     = tls_settings(req, options)
        @ssl_socket_class = options.ssl_socket_class
      end

      # Whether the request's settings match the remembered ones
      #
      # @param (see Connection#initialize)
      # @return [Boolean]
      # @api private
      def settings_match?(req, options)
        @proxy_settings == settings_copy(req.proxy) && @tls_settings == tls_settings(req, options) &&
          @ssl_socket_class.equal?(options.ssl_socket_class)
      end

      # The TLS settings a request connects with, or nil for plain HTTP
      #
      # @param (see Connection#initialize)
      # @return [OpenSSL::SSL::SSLContext, Hash, nil]
      # @api private
      def tls_settings(req, options)
        options.ssl_context || settings_copy(options.ssl) if req.uri.https?
      end

      # A copy of a settings Hash, so that later changes to it are noticed
      #
      # An empty or missing Hash gives nil, without allocating.
      #
      # @param [Hash, nil] settings
      # @return [Hash, nil]
      # @api private
      def settings_copy(settings)
        settings.dup unless settings.nil? || settings.empty?
      end

      # Sets up SSL context and starts TLS if needed
      # @param (see Connection#initialize)
      # @return [void]
      # @api private
      def start_tls(req, options)
        return unless req.uri.https? && !failed_proxy_connect?

        ssl_context = options.ssl_context

        unless ssl_context
          ssl_context = OpenSSL::SSL::SSLContext.new
          ssl_context.set_params(options.ssl || {})
        end

        @socket.start_tls(req.uri.host, options.ssl_socket_class, ssl_context)
      end

      # Open tunnel through proxy
      # @return [void]
      # @api private
      def send_proxy_connect_request(req)
        return unless req.uri.https? && req.using_proxy?

        @pending_request = true

        req.connect_using_proxy @socket

        @pending_request  = false
        @pending_response = true

        read_headers!
        handle_proxy_connect_response
      end

      # Process the proxy connect response
      # @return [void]
      # @api private
      def handle_proxy_connect_response
        @proxy_response_headers = @parser.headers

        if @parser.status_code != 200
          @failed_proxy_connect = true
          return
        end

        @parser.reset
        @pending_response = false
      end

      # Resets expiration of persistent connection
      # @return [void]
      # @api private
      def reset_timer
        @conn_expires_at = Time.now + @keep_alive_timeout if @persistent
      end

      # Store keep-alive state from parser
      # @return [void]
      # @api private
      def set_keep_alive
        return @keep_alive = false unless @persistent

        @keep_alive =
          case @parser.http_version
          when HTTP_1_0 # HTTP/1.0 requires opt in for Keep Alive
            @parser.headers[Headers::CONNECTION] == KEEP_ALIVE
          when HTTP_1_1 # HTTP/1.1 is opt-out
            @parser.headers[Headers::CONNECTION] != CLOSE
          else # Anything else we assume doesn't support it
            false
          end
      end

      # Check if the response body has a known framing mechanism
      #
      # @example
      #   body_framed?
      #
      # @return [Boolean]
      # @api private
      def body_framed?
        @parser.headers.include?(Headers::TRANSFER_ENCODING) ||
          @parser.headers.include?(Headers::CONTENT_LENGTH)
      end

      # Feeds some more data into parser
      # @return [void]
      # @raise [SocketReadError] when unable to read from socket
      # @raise [ResponseHeaderError] when the response headers are invalid
      # @api private
      def read_more(size)
        return if @parser.finished?

        value = @socket.readpartial(size, @buffer)
        if value == :eof
          @parser << ""
          :eof
        elsif value
          @parser << value
        end
      rescue IOError, SocketError, SystemCallError => e
        raise SocketReadError, "error reading from socket: #{e}", e.backtrace
      end
    end
  end
end
