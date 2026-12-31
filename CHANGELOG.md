# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/2.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `HTTP.nodelay` (and `HTTP::Session#nodelay`) now accepts an optional boolean,
  so `HTTP.nodelay(false)` disables `TCP_NODELAY` for a session. ([#863])

### Changed

- `TCP_NODELAY` is now enabled by default, matching `Net::HTTP`, curl, and
  most other HTTP clients. With Nagle's algorithm left on, the request sent
  right after a TLS handshake was held back until the server acknowledged the
  client's final handshake message, adding a round trip or a delayed-ACK
  timeout (roughly 40-90 ms) to every HTTPS request on a new connection.
  Requests are already coalesced into as few writes as possible, so Nagle's
  algorithm offered no benefit. Use `HTTP.nodelay(false)`, or pass
  `nodelay: false` to `HTTP::Client.new` or `HTTP::Options.new`, to restore
  the previous behavior. Sockets from a custom `socket_class` that do not
  support the option (e.g. UNIX sockets) are left untouched. ([#863])

### Fixed

- Building a default `Host` header now raises `HTTP::RequestError` when the
  request URI has a nil host (previously `NoMethodError`) or an empty host
  (e.g. `https:///path` or `https://:123/path`, which previously produced
  invalid `Host: ` / `Host: :123` headers). A non-empty host is required per
  RFC 9110 Section 7.2. ([#841])
- On JRuby, HTTP responses could intermittently hang forever (or time out)
  waiting for data that had already been received. JRuby's FFI does not retain
  Ruby references to procs assigned into `FFI::Struct` callback fields, so the
  JVM could garbage-collect llhttp's native callback trampolines while a parser
  was still in use, after which `llhttp_execute` succeeded without invoking any
  callbacks. Callback procs are now retained for the lifetime of the parser.
- `HTTP.digest_auth` no longer raises `NoMethodError` when a 401 response has
  several `WWW-Authenticate` headers, for example Basic and Digest, or one
  Digest challenge per algorithm (RFC 7616 Section 3.7). It uses the first
  Digest challenge. ([#872])

## [6.0.7] - 2026-12-22

### Security

- [GHSA-8wcq-jcmr-x237]: The `digest_auth` feature no longer answers a
  Digest challenge from a host that a redirect led to. Once a redirect leaves
  the original request's origin (scheme, host and port), later hops run
  without the feature, even when a later hop comes back to the origin, the
  same rule that applies to `Authorization` and caller cookies. Previously
  the host a redirect pointed to could get a digest response computed from
  the caller's password. `HTTP::Redirector#perform` now also yields whether
  the redirects have left the origin.
- [GHSA-8wcq-jcmr-x237]: A persistent client or session now prefixes input
  that doesn't start with `/` with `/` before appending it to the persistent
  origin. Previously input such as `@evil.com/x` or `.evil.com/x` extended
  the origin's authority, and a persistent session sent the request, with its
  headers, to that host.
- [GHSA-8wcq-jcmr-x237]: The request host is now checked for whitespace,
  and for being present, whenever a request is built. Previously the check
  only ran while building the default `Host` header, so when the caller set
  `Host` explicitly, a percent-encoded CR or LF in the URL host was written
  into the proxy `CONNECT` request line.
- [GHSA-8wcq-jcmr-x237]: The caching feature now reuses a stored response
  only for requests that send the same `Authorization` header and the same
  values for the headers named by the response's `Vary` header. A response
  with `Vary: *`, or with an invalid field name in `Vary`, is not stored.
  Previously a response stored for one user was served to clients branched
  from the same client with other credentials. Entries keep a SHA-256 digest
  of each selecting header in the new `Entry#secondary_key`, never the value
  itself.
- [GHSA-q3w3-fq3x-rhmc]: `HTTP.retriable` now waits at most 60 seconds
  between retries by default, including when the server's `Retry-After`
  header asks for longer. Previously `max_delay` defaulted to `Float::MAX`, so
  a server could make the client sleep without limit. Pass `max_delay:` to
  wait longer, or `Float::INFINITY` for the old behavior.
- [GHSA-q3w3-fq3x-rhmc]: A `Retry-After` date that matches the expected
  format but can't be parsed, such as one with a day of `0`, now counts as no
  delay. Previously it raised `ArgumentError` out of the retry loop.
- [GHSA-q3w3-fq3x-rhmc]: The `auto_inflate` feature now takes a `max_size:`
  option, in bytes. Reading an inflated body past it raises the new
  `HTTP::BodyTooLargeError`. A small compressed body can inflate to gigabytes,
  so set it when the server isn't trusted, for example
  `HTTP.use(auto_inflate: { max_size: 10 * 1024 * 1024 })`. It has no limit
  by default.
- [GHSA-q3w3-fq3x-rhmc]: A multipart part whose content type contains a CR
  or LF, or a custom multipart `boundary:` that does, now raises
  `HTTP::FormData::Error`. Previously the line break was written into the
  request body, where it could add headers to the part.

### Fixed

- With `auto_inflate`, each `readpartial` (and each chunk yielded by
  `Body#each`) now returns at most about 4 MiB of decompressed data.
  Previously a whole network read was inflated at once, so a highly
  compressed 16 KiB read could expand to roughly 16 MiB in a single chunk,
  defeating streaming as a way to bound memory use. Compressed input is now
  inflated in 4 KiB slices. ([#865])

## [6.0.6] - 2026-12-20

### Security

- [GHSA-r6f4-6p5w-wr8f]: A persistent session or client now opens a new
  connection when a request's TLS settings (`ssl_context`, `ssl` or
  `ssl_socket_class`) differ from the ones the current connection was opened
  with. Previously they were silently ignored, so a request that required
  certificate verification could be sent over a connection that an earlier
  request had opened without it. The same now applies to proxy settings, which
  were ignored in the same way. SSL contexts are compared by identity, so
  reuse one `OpenSSL::SSL::SSLContext` across requests rather than building
  one per request, or the connection will not be reused.

## [6.0.5] - 2026-12-06

### Security

- [GHSA-ghqf-g6r6-74qp]: When following redirects, cookies are now sent only
  to the hops they belong to. 6.0.0 stripped the `Cookie` header on
  cross-origin redirects, but the session's cookie jar wrote every cookie it
  held back into each redirect request, with no domain, path or `Secure`
  check. Cookies supplied by the caller (through `HTTP.cookies` or a `Cookie`
  header) and cookies set by a redirect response were sent to whatever host
  the redirect pointed to, and `Secure` cookies could be sent over plain
  HTTP. Cookies supplied by the caller are now sent only while the redirects
  stay on the original request's origin (scheme, host and port), like
  `Authorization`. Once a hop leaves that origin, they are not sent again,
  even when a later hop comes back to it. Cookies set by responses follow
  their `Domain`, `Path` and `Secure` attributes. ([#705])
- As part of the same fix, a redirect from `http://` to `https://` on the same
  host no longer carries cookies supplied by the caller, because the scheme is
  part of the origin. Cookies set by responses still follow it. To keep
  sending a cookie after the upgrade, request the `https://` URL directly.
  ([#705])
- [GHSA-ph5j-43wj-rccx]: Building a hash from a set of headers now takes
  linear time. `HTTP::Headers#to_h` and `#deconstruct_keys` rescanned every
  header once per distinct name, and `HTTP::Response.new` coerced the parsed
  headers through `#to_hash`, so a response with many distinct header names
  cost O(n²) CPU on every request, even when the caller never read the
  headers (50,000 names took minutes). `HTTP::Headers.coerce` now copies an
  `HTTP::Headers` directly, and `#merge!` and the cache's 304 revalidation
  (`HTTP::Features::Caching::Entry#update_headers!`) replace headers in one
  pass. A 304 that repeats a header now keeps all of its values instead of
  only the last. The per-thread header name normalization cache is also
  capped at 1,000 names and skips names longer than 64 bytes, so a server
  sending fresh or very long header names can no longer grow a long-lived
  client's memory without limit. Related behavior changes:
  - `HTTP::Headers#merge!` and `HTTP::Headers.coerce` keep the source order
    of interleaved names (`A, B, A` stays `A, B, A` rather than becoming
    `A, A, B`). Values of the same name keep their relative order as before.
  - Names that differ only in case (`Vary` and `vary`) keep their own wire
    names through `#merge!` and `.coerce`, instead of all taking the last
    spelling.
  - `HTTP::Headers#to_h` now maps every case variant of a name to one shared
    Array of values, so changing that Array through one key shows under the
    others too.
  - `HTTP::Response.new` no longer repeats the values of names that differ
    only in case. A response with `Set-Cookie: a=1` and `set-cookie: b=2`
    used to end up with four headers and four cookies, and n case variants
    of one name grew to n² headers.

## [6.0.4] - 2026-07-14

### Fixed

- On Ruby 3.4+ with `TCPSocket`, the redundant `Timeout.timeout` wrap around
  socket-level `connect_timeout` is removed. The native timeout is used alone,
  which avoids a slow `Thread` leak from `Timeout::Request` retention under
  abnormal exit paths (see [#542]). On Ruby 3.2/3.3 and with custom socket
  classes the previous `Timeout.timeout` wrap is preserved.

### Security

- [GHSA-r98x-p6m8-xcrv]: `HTTP::Request::Builder#make_request_uri` now
  rejects protocol-relative inputs (`//host/path`) when resolving against a
  configured `base_uri` or `persistent` origin. Previously such inputs were treated as network-path references per
  RFC 3986 §5.2 and replaced the base authority — via `URI#join` on the
  `base_uri` branch and via string concatenation on the `persistent` branch —
  allowing an attacker who controlled the path argument to redirect the
  request to an arbitrary host and leak any connection-scoped headers
  (`HTTP.auth(...)`, etc.).

## [6.0.3] - 2026-04-20

### Fixed

- Ship RBS signatures for downstream consumers. Previously only `sig/http.rbs`
  was packaged, but it referenced `LLHttp::Parser` and `LLHttp::Delegate`
  (defined only in the unshipped `sig/deps.rbs`), causing `Cannot find type
  LLHttp::Delegate` errors in Steep when loading `library "http"`. Public
  LLHttp stubs are now shipped in `sig/llhttp.rbs`, and `sig/manifest.yaml`
  declares stdlib dependencies so consumers don't need to re-list them.

## [6.0.2] - 2026-03-20

### Changed

- Improve gem push workflow security and reliability.

### Fixed

- Fix RBS syntax error.

## [6.0.1] - 2026-03-17

### Changed

- Exclude test files from gem package, reducing gem size by 50% (from 175 KB to 87 KB).

## [6.0.0] - 2026-03-17

### Added

- Block form for verb methods and `request` that auto-closes the connection
  after the block returns. `HTTP.get(url) { |response| response.status }` yields
  the response, closes the underlying connection, and returns the block's value.
  Works with all verb methods and chained options. ([#270])
- HTTP caching feature (`HTTP.use(:caching)`) that stores and reuses responses
  according to RFC 7234. Supports `Cache-Control` (`max-age`, `no-cache`,
  `no-store`), `Expires`, `ETag` / `If-None-Match`, and
  `Last-Modified` / `If-Modified-Since` for freshness checks and conditional
  revalidation. Ships with a default in-memory store; custom stores can be
  passed via `store:` option. Only GET and HEAD responses are cached. ([#223])
- `HTTP.digest_auth(user:, pass:)` for HTTP Digest Authentication (RFC 2617 /
  RFC 7616). Automatically handles 401 challenges with digest credentials,
  supporting MD5, SHA-256, MD5-sess, and SHA-256-sess algorithms with
  quality-of-protection negotiation. Works as a chainable feature:
  `HTTP.digest_auth(user: "admin", pass: "secret").get(url)` ([#448])
- Happy Eyeballs (RFC 8305) support via Ruby 3.4's native `TCPSocket`
  implementation. Connection attempts now try multiple addresses (IPv6 and
  IPv4) concurrently, improving reliability on dual-stack networks. Connect
  timeouts are passed natively to `TCPSocket` instead of using
  `Timeout.timeout`, avoiding `Thread.raise` interference with the Happy
  Eyeballs state machine. ([#739])
- `HTTP.base_uri` for setting a base URI that resolves relative request paths
  per RFC 3986. Supports chaining (`HTTP.base_uri("https://api.example.com/v1")
  .get("users")`), and integrates with `persistent` connections by deriving the
  host when omitted ([#519], [#512], [#493])
- `Request::Body#loggable?` and `Response::Body#loggable?` predicates, and a
  `binary_formatter` option for the logging feature. Binary bodies
  (IO/Enumerable request sources, binary-encoded request strings, and
  binary-encoded responses) are now formatted instead of dumped raw,
  preventing unreadable log output when transferring files like images or
  audio. Available formatters: `:stats` (default, logs byte count),
  `:base64` (logs base64-encoded content), or a custom `Proc`. Invalid
  formatter values raise `ArgumentError` ([#784])
- `Feature#on_request` and `Feature#around_request` lifecycle hooks, called
  before/around each request attempt (including retries), for per-attempt side
  effects like instrumentation spans and circuit breakers ([#826])
- Pattern matching support (`deconstruct_keys`) for Response, Response::Status,
  Headers, ContentType, and URI ([#642])
- Combined global and per-operation timeouts: global and per-operation timeouts
  are no longer mutually exclusive. Use
  `HTTP.timeout(global: 60, read: 30, write: 30, connect: 5)` to set both a
  global request timeout and individual operation limits ([#773])

### Changed

- Merged `http-form_data` gem into the main `http` gem. The `HTTP::FormData`
  module (including `Part`, `File`, `Multipart`, `Urlencoded`, and `CompositeIO`)
  is now shipped directly with `http` instead of being a separate dependency.
  The public API is unchanged.
- **Breaking:** `HTTP.persistent` now returns an `HTTP::Session` instead of an
  `HTTP::Client`. The session pools persistent clients per origin and exposes
  the same chainable API (`get`, `post`, `headers`, `follow`, etc.) plus a
  `close` method that shuts down all pooled connections. Code that called
  `HTTP::Client`-only methods on the return value will need updating. ([#557])
- **Breaking:** Convert options hash parameters to explicit keyword arguments
  across the public API. Methods like `HTTP.get(url, body: "data")` continue to
  work, but passing an explicit hash (e.g., `HTTP.get(url, {body: "data"})`) is
  no longer supported, and unrecognized keyword arguments now raise
  `ArgumentError`. Affected methods: all HTTP verb methods (`get`, `post`,
  etc.), `request`, `follow`, `retriable`, `URI.new`, `Request.new`,
  `Response.new`, `Redirector.new`, `Retriable::Performer.new`,
  `Retriable::DelayCalculator.new`, and `Timeout::Null.new` (and subclasses).
  `HTTP::URI.new` also no longer accepts `Addressable::URI` objects.
- **Breaking:** `addressable` is no longer a runtime dependency. It is now
  lazy-loaded only when parsing non-ASCII (IRI) URIs or normalizing
  internationalized hostnames. Install the `addressable` gem if you need
  non-ASCII URI support. ASCII-only URIs use Ruby's stdlib `URI` parser
  exclusively.
- **Breaking:** Extract request building into `HTTP::Request::Builder`. The
  `build_request` method has been removed from `Client`, `Session`, and the
  top-level `HTTP` module. Use `HTTP::Request::Builder.new(options).build(verb, uri)`
  to construct requests without executing them.
- **Breaking:** `HTTP::Response::Status` no longer inherits from `Delegator`.
  It now uses `Comparable` and `Forwardable` instead, providing `to_i`,
  `to_int`, and `<=>` for numeric comparisons and range matching. Code that
  called `__getobj__`/`__setobj__` or relied on implicit delegation of
  arbitrary `Integer` methods (e.g., `status.even?`) will need to be updated
  to use `status.code` instead
- **Breaking:** Chainable option methods (`.headers`, `.timeout`, `.cookies`,
  `.auth`, `.follow`, `.via`, `.use`, `.encoding`, `.nodelay`, `.basic_auth`,
  `.accept`) now return a thread-safe `HTTP::Session` instead of `HTTP::Client`.
  `Session` creates a new `Client` for each request, making it safe to share a
  configured session across threads. `HTTP.persistent` still returns
  `HTTP::Client` since persistent connections require mutable state. Code that
  calls HTTP verb methods (`.get`, `.post`, etc.) or accesses `.default_options`
  is unaffected. Code that checks `is_a?(HTTP::Client)` on the return value of
  chainable methods will need to be updated to check for `HTTP::Session`
- **Breaking:** `.retriable` now returns `HTTP::Session` instead of
  `HTTP::Retriable::Client`. Retry is a session-level option: it flows through
  `HTTP::Options` into `HTTP::Client#perform`, eliminating the need for
  separate `Retriable::Client` and `Retriable::Session` classes
- Improved error message when request body size cannot be determined to suggest
  setting `Content-Length` explicitly or using chunked `Transfer-Encoding` ([#560])
- **Breaking:** `Connection#readpartial` now raises `EOFError` instead of
  returning `nil` at end-of-stream, and supports an `outbuf` parameter,
  conforming to the `IO#readpartial` API. `Body#readpartial` and
  `Inflater#readpartial` also raise `EOFError` ([#618])
- **Breaking:** Stricter timeout options parsing: `.timeout()` with a Hash now
  rejects unknown keys, non-numeric values, string keys, and empty hashes ([#754])
- Bumped min llhttp dependency version
- **Breaking:** Handle responses in the reverse order from the requests ([#776])
- **Breaking:** `Response#cookies` now returns `Array<HTTP::Cookie>` instead of
  `HTTP::CookieJar`. The `cookies` option has been removed from `Options`;
  `Chainable#cookies` now sets the `Cookie` header directly with no implicit
  merging — the last `.cookies()` call wins ([#536])
- Cookie jar management during redirects moved from `Redirector` to `Session`.
  `Redirector` is now a pure redirect-following engine with no cookie
  awareness; `Session#request` manages cookies across redirect hops
- **Breaking:** `HTTP::Options.new`, `HTTP::Client.new`, and `HTTP::Session.new`
  now accept keyword arguments instead of an options hash. For example,
  `HTTP::Options.new(response: :body)` continues to work, but
  `HTTP::Options.new({response: :body})` must be updated to
  `HTTP::Options.new(**options)`. Invalid option names now raise
  `ArgumentError` automatically ([#447])

### Removed

- `HTTP::URI` setter methods (`scheme=`, `user=`, `password=`, `authority=`,
  `origin=`, `port=`, `request_uri=`, `fragment=`) and normalized accessors
  (`normalized_user`, `normalized_password`, `normalized_port`,
  `normalized_path`, `normalized_query`) that were delegated to
  `Addressable::URI` but never used internally
- `HTTP::URI#origin` is no longer delegated to `Addressable::URI`. The new
  implementation follows RFC 6454, normalizing scheme and host to lowercase
  and excluding user info from the origin string
- `HTTP::URI#request_uri` is no longer delegated to `Addressable::URI`
- `HTTP::URI#omit` is no longer delegated to `Addressable::URI` and now
  returns `HTTP::URI` instead of `Addressable::URI` ([#491])
- `HTTP::URI#query_values` and `HTTP::URI#query_values=` delegations to
  `Addressable::URI`. Query parameter merging now uses stdlib
  `URI.decode_www_form`/`URI.encode_www_form`
- `HTTP::URI` delegations for `normalized_scheme`, `normalized_authority`,
  `normalized_fragment`, and `authority` to `Addressable::URI`. The URI
  normalizer now inlines these operations directly
- `HTTP::URI#join` is no longer delegated to `Addressable::URI` and now
  returns `HTTP::URI` instead of `Addressable::URI`. Uses stdlib `URI.join`
  with automatic percent-encoding of non-ASCII characters ([#491])
- `HTTP::URI.form_encode` no longer delegates to `Addressable::URI`. Uses
  stdlib `URI.encode_www_form` instead
- **Breaking:** Drop Ruby 2.x support
- **Breaking:** Remove `Headers::Mixin` and the `[]`/`[]=` delegators on
  `Request` and `Response`. Use `request.headers["..."]` and
  `response.headers["..."]` instead ([#537])

### Fixed

- `Inflater` no longer raises `Zlib::BufError` when a response declares
  `Content-Encoding: gzip` (or deflate) but the body is not valid compressed
  data. This commonly occurred when following redirects with `auto_inflate`
  enabled, because the redirect response had a `Content-Encoding` header but a
  non-compressed body. ([#621])
- Persistent connections now auto-flush unread response bodies before sending
  the next request, instead of raising `StateError`. Bodies up to 1 MiB are
  drained transparently; larger bodies cause the connection to close and reopen.
  This prevents the silent body clobbering described in [#371], where an unread
  response body would return `""` after a subsequent request. ([#371])
- `Response#content_length` now handles duplicate `Content-Length` headers per
  RFC 7230 Section 3.3.2. When all values are identical, they are collapsed into
  a single valid value. When values conflict, `nil` is returned instead of
  raising `TypeError`. ([#566])
- HTTP 1xx informational responses (e.g. `100 Continue`) are now transparently
  skipped, returning the final response. This was a regression introduced when
  the parser was migrated from http-parser to llhttp. ([#667])
- Redirect loop detection now considers cookies, so a redirect back to the
  same URL with different cookies is no longer falsely detected as an endless
  loop. Fixes cookie-dependent redirect flows where a server sets a cookie on
  one hop and expects it on the next. ([#544])
- Per-operation timeouts (`HTTP.timeout(read: n, write: n, connect: n)`) no
  longer default unspecified values to 0.25 seconds. Omitted timeouts now mean
  no timeout for that operation, matching the behavior when no timeout is
  configured at all. ([#579])
- Per-operation timeout handler now correctly handles `:wait_writable` from
  `read_nonblock` and `:wait_readable` from `write_nonblock` on SSL sockets
  during TLS renegotiation. Previously these symbols were returned as data
  instead of being waited on. ([#358])
- Persistent sessions now follow cross-origin redirects instead of raising
  `StateError`. `HTTP.persistent` returns an `HTTP::Session` that pools one
  `HTTP::Client` per origin, so redirects to a different domain transparently
  open (and reuse) a separate persistent connection. Cookie management is
  preserved across all hops. ([#557])
- Chaining configuration methods (`.headers`, `.auth`, `.cookies`, etc.) on a
  persistent session no longer breaks connection reuse. Child sessions created
  by chaining now share the parent's connection pool, so
  `HTTP.persistent(host).headers(...).get(path)` reuses the same underlying
  TCP connection across calls. ([#372])
- `HTTP::URI.form_encode` now encodes newlines as `%0A` instead of
  `%0D%0A` ([#449])
- Thread-safety: `Headers::Normalizer` cache is now per-thread via
  `Thread.current`, eliminating a potential race condition when multiple
  threads share a normalizer instance
- Instrumentation feature now correctly starts a new span for each retry
  attempt, fixing `NoMethodError` with `ActiveSupport::Notifications` when
  using `.retriable` with the instrumentation feature ([#826])
- Raise `HTTP::URI::InvalidError` for malformed or schemeless URIs and
  `ArgumentError` for nil or empty URIs, instead of confusing
  `UnsupportedSchemeError` or `Addressable::URI::InvalidURIError` ([#565])
- Strip `Authorization` and `Cookie` headers when following redirects to a
  different origin (scheme, host, or port) to prevent credential leakage
  ([#516], [#770])
- AutoInflate now preserves the response charset encoding instead of
  defaulting to `Encoding::BINARY` ([#535])
- `LocalJumpError` when using instrumentation with instrumenters that
  unconditionally yield in `#instrument` (e.g., `ActiveSupport::Notifications`)
  ([#673])
- Logging feature no longer eagerly consumes the response body at debug level;
  body chunks are now logged as they are streamed, preserving
  `response.body.each` ([#785])

[Unreleased]: https://github.com/httprb/http/compare/v6.0.7...HEAD
[6.0.7]: https://github.com/httprb/http/compare/v6.0.6...v6.0.7
[6.0.6]: https://github.com/httprb/http/compare/v6.0.5...v6.0.6
[6.0.5]: https://github.com/httprb/http/compare/v6.0.4...v6.0.5
[6.0.4]: https://github.com/httprb/http/compare/v6.0.3...v6.0.4
[6.0.3]: https://github.com/httprb/http/compare/v6.0.2...v6.0.3
[6.0.2]: https://github.com/httprb/http/compare/v6.0.1...v6.0.2
[6.0.1]: https://github.com/httprb/http/compare/v6.0.0...v6.0.1
[6.0.0]: https://github.com/httprb/http/compare/v5.3.1...v6.0.0

[#223]: https://github.com/httprb/http/issues/223
[#270]: https://github.com/httprb/http/issues/270
[#358]: https://github.com/httprb/http/issues/358
[#371]: https://github.com/httprb/http/issues/371
[#372]: https://github.com/httprb/http/issues/372
[#447]: https://github.com/httprb/http/issues/447
[#448]: https://github.com/httprb/http/issues/448
[#449]: https://github.com/httprb/http/issues/449
[#491]: https://github.com/httprb/http/issues/491
[#493]: https://github.com/httprb/http/pull/493
[#512]: https://github.com/httprb/http/issues/512
[#516]: https://github.com/httprb/http/issues/516
[#519]: https://github.com/httprb/http/issues/519
[#535]: https://github.com/httprb/http/issues/535
[#536]: https://github.com/httprb/http/issues/536
[#537]: https://github.com/httprb/http/issues/537
[#542]: https://github.com/httprb/http/issues/542
[#544]: https://github.com/httprb/http/issues/544
[#557]: https://github.com/httprb/http/issues/557
[#560]: https://github.com/httprb/http/pull/560
[#565]: https://github.com/httprb/http/issues/565
[#566]: https://github.com/httprb/http/issues/566
[#579]: https://github.com/httprb/http/issues/579
[#618]: https://github.com/httprb/http/pull/618
[#621]: https://github.com/httprb/http/issues/621
[#642]: https://github.com/httprb/http/issues/642
[#667]: https://github.com/httprb/http/issues/667
[#673]: https://github.com/httprb/http/issues/673
[#739]: https://github.com/httprb/http/issues/739
[#754]: https://github.com/httprb/http/pull/754
[#770]: https://github.com/httprb/http/issues/770
[#773]: https://github.com/httprb/http/issues/773
[#776]: https://github.com/httprb/http/issues/776
[#784]: https://github.com/httprb/http/issues/784
[#785]: https://github.com/httprb/http/issues/785
[#705]: https://github.com/httprb/http/issues/705
[#826]: https://github.com/httprb/http/issues/826
[#841]: https://github.com/httprb/http/pull/841
[#865]: https://github.com/httprb/http/pull/865
[#863]: https://github.com/httprb/http/issues/863
[#872]: https://github.com/httprb/http/pull/872

[GHSA-8wcq-jcmr-x237]: https://github.com/httprb/http/security/advisories/GHSA-8wcq-jcmr-x237
[GHSA-q3w3-fq3x-rhmc]: https://github.com/httprb/http/security/advisories/GHSA-q3w3-fq3x-rhmc
[GHSA-r6f4-6p5w-wr8f]: https://github.com/httprb/http/security/advisories/GHSA-r6f4-6p5w-wr8f
[GHSA-ghqf-g6r6-74qp]: https://github.com/httprb/http/security/advisories/GHSA-ghqf-g6r6-74qp
[GHSA-ph5j-43wj-rccx]: https://github.com/httprb/http/security/advisories/GHSA-ph5j-43wj-rccx
[GHSA-r98x-p6m8-xcrv]: https://github.com/httprb/http/security/advisories/GHSA-r98x-p6m8-xcrv
