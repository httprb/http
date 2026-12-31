# frozen_string_literal: true

require "http/cookie"
require "http/headers"

module HTTP
  # Cookie state for one request and the redirects it follows
  #
  # Each hop gets only the cookies that may be sent to its URI, using the
  # jar's domain, path and Secure rules. Cookies the caller supplied in the
  # initial request's Cookie header are sent only while the redirects stay on
  # that request's origin (scheme, host and port). Once a hop leaves it, they
  # are not sent again, even to a later hop back on the origin. This is the
  # rule that applies to Authorization.
  #
  # @api private
  class RedirectCookies
    # Create cookie state from the initial request
    #
    # @param request [HTTP::Request] the initial request
    # @return [RedirectCookies]
    # @api private
    def initialize(request)
      @origin = request.uri.origin
      @jar    = CookieJar.new
      @own    = load(request)
    end

    # Store cookies from the response's Set-Cookie headers
    #
    # A cookie with an empty value deletes the matching stored cookie.
    #
    # @param response [HTTP::Response] the response
    # @return [void]
    # @api private
    def store(response)
      response.cookies.each do |cookie|
        if cookie.value.empty?
          @jar.delete(cookie)
        else
          @jar.add(cookie)
        end
      end
    end

    # Set the request's Cookie header to the cookies that may be sent to it
    #
    # @param request [HTTP::Request] the redirect request
    # @return [void]
    # @api private
    def apply(request)
      cookies = cookies_for(request.uri)

      if cookies.empty?
        request.headers.delete(Headers::COOKIE)
      else
        request.headers.set(Headers::COOKIE, cookies.map { |c| "#{c.name}=#{c.value}" }.join("; "))
      end
    end

    private

    # Add the caller's cookies to the jar as host-only cookies for every path
    #
    # Each cookie is created with the request's origin, which has no path,
    # so the cookie is host-only and its default path is "/".
    #
    # @param request [HTTP::Request] the initial request
    # @return [Array<HTTP::Cookie>] the cookies added
    # @api private
    def load(request)
      header = request.headers[Headers::COOKIE].to_s

      Cookie.cookie_value_to_hash(header).map do |name, value|
        cookie = Cookie.new(name, value, origin: @origin)
        @jar.add(cookie)
        cookie
      end
    end

    # Select the cookies that may be sent to a URI
    #
    # Hops must be passed in order. The first hop off the original origin
    # stops the caller's cookies for the rest of the redirects.
    #
    # @param uri [HTTP::URI] the request URI
    # @return [Array<HTTP::Cookie>]
    # @api private
    def cookies_for(uri)
      @left ||= !@origin.eql?(uri.origin)
      cookies = @jar.cookies(uri)
      return cookies unless @left

      cookies.reject { |cookie| @own.any? { |own| own.equal?(cookie) } }
    end
  end
end
