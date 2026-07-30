# Changelog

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
