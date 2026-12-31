# frozen_string_literal: true

require_relative "duel_helper"

# Every request builds its headers, and every response's headers are
# looked up by name. Names are normalized through a per-thread cache,
# which each benchmark warms in `once`.

duel "headers: build 5 from a hash" do
  once do
    @hash = { "Accept" => "application/json", "Authorization" => "Bearer abc123",
              "User-Agent" => "MyApp/1.0", :content_type => "text/plain", "X-Request-Id" => "42" }
    HTTP::Headers.coerce(@hash)
  end
  HTTP::Headers.coerce(@hash)
end

duel "headers: build 50 from a hash" do
  once do
    @hash = Array.new(50) { |i| ["X-Custom-Header-#{i}", "value-#{i}"] }.to_h
    HTTP::Headers.coerce(@hash)
  end
  HTTP::Headers.coerce(@hash)
end

duel "headers: look up a response's headers" do
  once { @headers = HTTP::Headers.coerce(api_response_headers) }
  @headers["Content-Type"]
  @headers["ETag"]
  @headers.get("Vary")
  @headers.include?("Transfer-Encoding")
end

duel "headers: merge request headers" do
  once do
    @defaults = HTTP::Headers.coerce("Accept" => "application/json", "User-Agent" => "MyApp/1.0")
    @extra = { "Authorization" => "Bearer abc123", "Accept" => "text/html", "X-Request-Id" => "42" }
    @defaults.merge(@extra)
  end
  @defaults.merge(@extra)
end

# Many distinct names, as a hostile server can send: each of these is
# linear in the number of headers, and rescanning the headers once per
# name (as before GHSA-ph5j-43wj-rccx) makes it about a thousand times
# slower here, not a few percent.
many_names = lambda do
  @headers = HTTP::Headers.new
  1_000.times { |i| @headers.add("X-Header-#{i}", "value #{i}") }
end

duel("headers: hash 1,000 distinct names", setup: many_names) { @headers.to_h }

duel("headers: deconstruct 1,000 distinct names", setup: many_names) { @headers.deconstruct_keys(nil) }

duel("headers: copy 1,000 distinct names", setup: many_names) { HTTP::Headers.coerce(@headers) }

duel "headers: merge 1,000 distinct names" do
  once do
    instance_exec(&many_names)
    @base = HTTP::Headers.coerce("Accept" => "application/json", "X-Header-0" => "old")
  end
  @base.merge(@headers)
end
