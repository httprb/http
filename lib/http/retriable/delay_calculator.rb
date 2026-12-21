# frozen_string_literal: true

module HTTP
  module Retriable
    # Calculates retry delays with support for Retry-After headers
    # @api private
    class DelayCalculator
      # Longest wait between retries unless max_delay says otherwise
      #
      # A Retry-After header comes from the server, so without a cap a
      # server could make the client sleep for as long as it liked.
      DEFAULT_MAX_DELAY = 60

      # Initializes the delay calculator
      #
      # @param [#call, Numeric, nil] delay delay value or proc
      # @param [#to_f] max_delay maximum delay cap in seconds
      # @api private
      # @return [HTTP::Retriable::DelayCalculator]
      def initialize(delay: nil, max_delay: DEFAULT_MAX_DELAY)
        @max_delay = Float(max_delay)
        if delay.respond_to?(:call)
          @delay_proc = delay
        else
          @delay = delay
        end
      end

      # Calculates delay for the given iteration
      #
      # @param [Integer] iteration
      # @param [HTTP::Response, nil] response
      # @api private
      # @return [Numeric]
      def call(iteration, response)
        delay = if response && (retry_header = response.headers["Retry-After"])
                  delay_from_retry_header(retry_header)
                else
                  calculate_delay_from_iteration(iteration)
                end

        ensure_delay_in_bounds(delay)
      end

      # Pattern matching RFC 2822 formatted dates in Retry-After headers
      RFC2822_DATE_REGEX = /^
        (?:Sun|Mon|Tue|Wed|Thu|Fri|Sat),\s+
        (?:0[1-9]|[1-2]?[0-9]|3[01])\s+
        (?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\s+
        (?:19[0-9]{2}|[2-9][0-9]{3})\s+
        (?:2[0-3]|[0-1][0-9]):(?:[0-5][0-9]):(?:60|[0-5][0-9])\s+
        GMT
      $/x

      # Parses delay from Retry-After header value
      #
      # A date that matches the format but isn't a real date (such as day 0)
      # counts as no delay, like any other value that can't be parsed.
      #
      # @param [String] value
      # @api private
      # @return [Numeric]
      def delay_from_retry_header(value)
        value = String(value).strip

        case value
        when RFC2822_DATE_REGEX then DateTime.rfc2822(value).to_time - Time.now.utc
        when /\A\d+$/           then value.to_i
        else 0
        end
      rescue ArgumentError
        0
      end

      # Calculates delay based on iteration number
      #
      # @param [Integer] iteration
      # @api private
      # @return [Numeric]
      def calculate_delay_from_iteration(iteration)
        if @delay_proc
          @delay_proc.call(iteration)
        elsif @delay
          @delay
        else
          delay = (2**(iteration - 1)) - 1
          delay_noise = rand
          delay + delay_noise
        end
      end

      # Clamps delay to configured bounds
      #
      # @param [Numeric] delay
      # @api private
      # @return [Numeric]
      def ensure_delay_in_bounds(delay)
        Float(delay.clamp(0, @max_delay))
      end
    end
  end
end
