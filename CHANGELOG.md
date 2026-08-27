# Changelog

## 1.0.4

Adds real HTTP/2 support and rounds off a handful of gaps that showed up
against Python's `requests` (and `requests`+`urllib3`) feature set.

### Added
- **HTTP/2 support**, implemented from scratch on top of stdlib
  `Socket`/`OpenSSL` (ALPN negotiation, HPACK header compression with
  Huffman coding, frame multiplexing, flow control) - no external gems.
  `Requests::Http2Adapter` is a drop-in `HTTPAdapter` replacement:
  `Requests::Session.new(http2: true)`, `session.http2!`, or per-call
  `http2: true` on any request/`download`. Transparently falls back to
  HTTP/1.1 for plain `http://` URLs, proxied requests, or servers that
  don't negotiate `h2` over ALPN.
- `Session#trust_env` (default `true`) - proxies are now picked up from
  `HTTP_PROXY`/`HTTPS_PROXY`/`NO_PROXY` (and lowercase variants) when no
  explicit `proxies:` is set, matching python `requests`' default
  behavior. Set `session.trust_env = false` to opt out.
- Retry backoff now honors a server's `Retry-After` header (seconds or
  HTTP-date) when retrying a status in `status_forcelist`, instead of
  always using the fixed `backoff_factor * attempt` formula.
- `Session#head!` / `#options!` and module-level `Requests.get!` /
  `#post!` / `#put!` / `#patch!` / `#delete!` / `#head!` / `#options!` -
  the raise-on-error helpers now cover every verb at both levels.
- `Requests.session(**opts)` now forwards keyword args (e.g.
  `Requests.session(http2: true)`) instead of always building a bare
  `Session.new`.

### Fixed
- Resolved a leftover unresolved git merge conflict in this file.

## 1.0.3

Focused on the two things people actually hit walls on with a stdlib-only
client: downloading big files without blowing up memory, and cookies that
behave like cookies instead of a flat global hash.

### Added
- **Real connection pooling.** `HTTPAdapter` now keeps the underlying
  `Net::HTTP` connection open and reuses it for subsequent requests to the
  same host/port/proxy instead of doing a fresh TCP+TLS handshake every
  single call. Connections are dropped and reopened automatically if the
  server closes them or an error occurs. `Session#close` now actually
  closes every pooled connection instead of being a no-op.
- **`Session#download(url, to:, ...)` / `Requests.download(url, to:, ...)`
  now streams the response straight to disk in chunks** instead of
  buffering the whole file in memory first. Options: `chunk_size:`,
  `resume: true` (sends a `Range` header and appends to a partially
  downloaded file), `progress: ->(downloaded, total) { ... }`.
  Handles gzip/deflate on the fly, one chunk at a time.
- **`Requests::Jar` is now a real, domain-and-path-aware cookie jar**
  instead of a flat name => value hash. Cookies set by one host are no
  longer sent to every other host through the same session. Supports
  `secure`, `http_only`, `expires`/`Max-Age`, explicit `set(name, value,
  domain:, path:, secure:, http_only:, expires:)`, `for_domain(host)`,
  and `for_url(url)`.
- `Jar#save(path)` / `Requests::Jar.load(path)` - persist a cookie jar to
  a JSON file and load it back later (survives process restarts, useful
  for scripts that log in once and reuse the session cookies).
- `HTTPAdapter#status_forcelist` - retry on specific response status codes
  (e.g. `[502, 503, 504]`), on top of the existing connection-error retries.
- `Session#put!` / `#patch!` / `#delete!` to match the existing `get!` /
  `post!` raise-on-error helpers.

### Fixed
- A custom adapter passed to `Session#mount` with its own `max_retries`,
  `backoff_factor`, or `status_forcelist` no longer gets silently
  overwritten back to the session's defaults on the next request.

## 1.0.2

Big cleanup pass. Split the single `lib/requests.rb` file into a proper
`lib/requests/*` structure, fixed several real bugs, and filled in a bunch
of gaps vs. the python `requests` API.

### Fixed
- **`Content-Type` header silently dropped on redirects.** The request body
  was only built once, but the header carrying its `Content-Type` was set
  on a headers hash that got thrown away and rebuilt on every redirect hop.
  A 307/308 redirect that correctly preserved the POST body would send it
  with no `Content-Type` at all. Body + content type are now computed once
  and carried through the whole redirect chain.
- **Binary multipart uploads could raise `Encoding::CompatibilityError`.**
  The multipart body was being built as a UTF-8 string; appending raw
  binary file content (an image, a zip, whatever) onto it blew up the
  moment the bytes weren't valid UTF-8. The body is now built as
  `ASCII-8BIT` from the start.
- **Request bodies silently disappeared on GET/DELETE.** The code only
  attached a body when `request_body_permitted?` was true, which is `false`
  for GET in net/http. Some APIs (Elasticsearch, various search/query
  APIs) intentionally send a JSON body with GET - that's now respected.
- **Confusing `unexpected token` errors from `Response#json`.** Calling
  `.json` on a response that came back as an HTML error/login page (very
  common when you hit a WAF, an expired-auth redirect, or the wrong host)
  raised a bare `JSON::ParserError`-wrapped message with no context. The
  error now says plainly that it looks like an HTML page, includes the
  status code, and shows a truncated preview of the body.
- Deflate-compressed bodies missing the zlib header (some servers send raw
  deflate) now fall back to a raw inflate instead of raising.
- `Requests::Timeout` / `ConnectTimeout` / `ReadTimeout` now share a
  `Requests::Timeoutable` module so you can `rescue Requests::Timeoutable`
  and catch both connect and read timeouts in one line, closer to python's
  `except requests.Timeout`.

### Added
- `Response#status` (alias of `status_code`), `#is_redirect?`,
  `#is_permanent_redirect?`, `#client_error?`, `#server_error?`.
- `Response#save_to(path)` to stream a body straight to disk.
- `Response#request` is now a small `PreparedRequest` object (still
  supports `resp.request[:url]` hash-style access for old code).
- `Session#mount(prefix, adapter)` + `Requests::HTTPAdapter` - swap out the
  transport layer per URL prefix, loosely modeled on python's adapters.
- Built-in retry support: `retries:`/`Session#retries` and
  `backoff_factor:` for transient connection errors on idempotent methods.
- `Session#get!` / `#post!` - like `get`/`post` but raise immediately on
  a non-2xx/3xx response.
- `Requests.download(url, to: path)` convenience method.
- `Requests::InvalidSchema` (scheme present but not http/https) as a
  companion to the existing `MissingSchema` (no scheme at all).
- Cross-host redirect now strips the `Authorization` header instead of
  forwarding your bearer token / basic auth to whatever host the
  `Location` header pointed at.
- A real test suite under `spec/` (plain minitest, no network calls).
- `Makefile` with `test`, `console`, `build`, `install`, `release`, `lint`.
- `Requests::CaseInsensitiveDict` / `Requests::CookieJar` aliases for
  people coming from the python naming.

## 1.0.0 / 2.0.0

Initial single-file releases.
