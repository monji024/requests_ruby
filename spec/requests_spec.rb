# frozen_string_literal: true

require 'minitest/autorun'
require_relative '../lib/requests'

class CIHashTest < Minitest::Test
  def test_case_insensitive_access
    h = Requests::CIHash.new('Content-Type' => 'application/json')
    assert_equal 'application/json', h['content-type']
    assert_equal 'application/json', h['CONTENT-TYPE']
  end
  def test_key_preserves_last_casing
    h = Requests::CIHash.new
    h['X-Foo'] = '1'
    h['x-foo'] = '2'
    assert_equal '2', h['X-FOO']
    assert_equal ['x-foo'], h.keys
  end
  def test_merge_bang_accepts_nil
    h = Requests::CIHash.new('A' => '1')
    h.merge!(nil)
    assert_equal '1', h['a']
  end
end

class JarTest < Minitest::Test
  def test_to_header_format
    j = Requests::Jar.new
    j['session'] = 'abc'
    j['theme'] = 'dark'
    assert_equal 'session=abc; theme=dark', j.to_header
  end

  def test_get_with_default
    j = Requests::Jar.new
    assert_nil j.get('missing')
    assert_equal 'x', j.get('missing', 'x')
  end
end
class StatusCodesTest < Minitest::Test
  def test_lookup_by_name
    assert_equal 200, Requests.codes.ok
    assert_equal 404, Requests.codes.not_found
    assert_equal 418, Requests.codes.im_a_teapot
  end

  def test_aliases
    assert_equal 200, Requests.codes.okay
    assert_equal 200, Requests.codes.all_good
  end
end

class ExceptionsTest < Minitest::Test
  def test_request_exception_carries_response
    resp = Requests::Response.new
    resp.status_code = 500
    err = Requests::HTTPError.new('boom', response: resp)
    assert_same resp, err.response
  end

  def test_timeoutable_catches_both_timeout_types
    caught = []
    [Requests::ConnectTimeout, Requests::ReadTimeout].each do |klass|
      begin
        raise klass, 'nope'
      rescue Requests::Timeoutable
        caught << klass
      end
    end
    assert_equal [Requests::ConnectTimeout, Requests::ReadTimeout], caught
  end
end

class ResponseTest < Minitest::Test
  def make_response(status:, body:, content_type: 'application/json')
    r = Requests::Response.new
    r.status_code = status
    r.raw_body = body
    r.headers = Requests::CIHash.new('Content-Type' => content_type)
    r.encoding = 'UTF-8'
    r.url = 'https://api.example.com/thing'
    r.reason = status == 200 ? 'OK' : 'Not Found'
    r
  end

  def test_json_happy_path
    r = make_response(status: 200, body: '{"a":1}')
    assert_equal({ 'a' => 1 }, r.json)
  end

  def test_json_on_html_error_page_gives_useful_message
    r = make_response(status: 404, body: '<!DOCTYPE html><html><body>not found</body></html>')
    err = assert_raises(Requests::JSONDecodeError) { r.json }
    assert_match(/HTML page/, err.message)
    assert_match(/404/, err.message)
  end

  def test_raise_for_status_ok
    r = make_response(status: 200, body: '{}')
    assert_same r, r.raise_for_status
  end

  def test_raise_for_status_client_error
    r = make_response(status: 404, body: 'nope')
    err = assert_raises(Requests::HTTPError) { r.raise_for_status }
    assert_match(/404 Client Error/, err.message)
  end

  def test_status_alias
    r = make_response(status: 201, body: '{}')
    assert_equal 201, r.status
  end
end

class PreparedRequestTest < Minitest::Test
  def test_hash_and_method_access_both_work
    pr = Requests::PreparedRequest.new(method: 'POST', url: 'https://x.test/y', headers: {}, body: 'hi')
    assert_equal 'POST', pr.method
    assert_equal 'POST', pr[:method]
    assert_equal 'hi', pr[:body]
  end
end

class SessionInternalsTest < Minitest::Test
  def setup
    @session = Requests::Session.new
  end

  def test_build_qs_hash
    qs = @session.send(:build_qs, { a: 1, b: 'x y' })
    assert_equal 'a=1&b=x+y', qs
  end

  def test_build_qs_array_values
    qs = @session.send(:build_qs, { tag: %w[ruby http] })
    assert_equal 'tag=ruby&tag=http', qs
  end

  def test_build_body_json
    body, ctype = @session.send(:build_body, json: { a: 1 })
    assert_equal '{"a":1}', body
    assert_equal 'application/json', ctype
  end

  def test_build_multipart_survives_binary_content
    binary = (0..255).to_a.pack('C*') # every byte value, definitely not valid utf-8
    body, ctype = @session.send(:build_body, data: { name: 'x' }, files: { avatar: ['pic.bin', binary, 'application/octet-stream'] })
    assert ctype.start_with?('multipart/form-data')
    refute_nil body
  end

  def test_validate_url_rejects_missing_scheme
    assert_raises(Requests::MissingSchema) { @session.send(:validate_url!, 'example.com/foo') }
  end

  def test_validate_url_rejects_bad_scheme
    assert_raises(Requests::InvalidSchema) { @session.send(:validate_url!, 'ftp://example.com/foo') }
  end
end

class HPACKTest < Minitest::Test
  def test_huffman_round_trip
    ['', 'a', '/', 'https', 'example.com', 'application/json; charset=utf-8', 'x' * 500].each do |s|
      assert_equal s, Requests::HPACK::Huffman.decode(Requests::HPACK::Huffman.encode(s))
    end
  end
  def test_encoder_decoder_round_trip
    headers = [
      [':method', 'GET'], [':scheme', 'https'], [':path', '/a/b?x=1'], [':authority', 'example.com'],
      ['user-agent', 'requests_ruby/1.0.4'], ['accept', '*/*'], ['x-custom', 'hello world 123']
    ]
    blob = Requests::HPACK::Encoder.new.encode(headers)
    assert_equal headers, Requests::HPACK::Decoder.new.decode(blob)
  end
  def test_decoder_handles_indexed_static_entry
    blob = Requests::HPACK::Integer.encode(2, 7, 0x80)
    assert_equal [[':method', 'GET']], Requests::HPACK::Decoder.new.decode(blob)
  end
  def test_decoder_tracks_dynamic_table_across_calls
    dec = Requests::HPACK::Decoder.new
    literal_with_indexing = [0x40].pack('C') + [0x0c].pack('C') + 'x-request-id' + [0x06].pack('C') + 'abc123'
    assert_equal [['x-request-id', 'abc123']], dec.decode(literal_with_indexing)
    idx = Requests::HPACK::Integer.encode(62, 7, 0x80)
    assert_equal [['x-request-id', 'abc123']], dec.decode(idx)
  end
end

class Http2AdapterTest < Minitest::Test
  def setup
    @adapter = Requests::Http2Adapter.new
  end
  def test_non_https_delegates_to_http1_fallback
    refute @adapter.send(:usable?, URI.parse('http://example.com'), {})
  end
  def test_proxied_https_delegates_to_http1_fallback
    refute @adapter.send(:usable?, URI.parse('https://example.com'), { 'https' => 'http://127.0.0.1:8080' })
  end
  def test_plain_https_is_usable
    assert @adapter.send(:usable?, URI.parse('https://example.com'), {})
  end
  def test_build_headers_uses_pseudo_headers_and_strips_host
    hdrs = Requests::CIHash.new('Host' => 'ignored.example.com', 'Accept' => '*/*')
    list = @adapter.send(:build_headers, 'get', URI.parse('https://example.com/x?y=1'), hdrs)
    assert_equal [':method', 'GET'], list[0]
    assert_equal [':scheme', 'https'], list[1]
    assert_equal [':path', '/x?y=1'], list[2]
    assert_equal [':authority', 'example.com'], list[3]
    refute list.any? { |k, _| k.to_s.downcase == 'host' }
    assert_includes list, ['Accept', '*/*']
  end
  def test_retry_delay_prefers_numeric_retry_after_header
    resp = Requests::Http2Response.new([[':status', '429'], ['retry-after', '2']], '')
    assert_equal 2, @adapter.send(:retry_delay, resp, 1)
  end
  def test_retry_delay_falls_back_to_backoff_factor
    @adapter.backoff_factor = 0.5
    resp = Requests::Http2Response.new([[':status', '503']], '')
    assert_in_delta 1.0, @adapter.send(:retry_delay, resp, 2), 0.001
  end
end

class Http2ResponseTest < Minitest::Test
  def test_exposes_status_headers_and_body
    r = Requests::Http2Response.new([[':status', '200'], ['content-type', 'text/plain'], ['set-cookie', 'a=1'], ['set-cookie', 'b=2']], 'hi')
    assert_equal '200', r.code
    assert_equal 'text/plain', r['content-type']
    assert_equal 'hi', r.body
    assert_equal ['a=1', 'b=2'], r.get_fields('set-cookie')
    assert_equal 'Ok', r.message
  end
end

class SessionHttp2Test < Minitest::Test
  def test_session_defaults_to_http1
    s = Requests::Session.new
    assert_instance_of Requests::HTTPAdapter, s.send(:adapter_for, 'https://example.com')
  end
  def test_session_can_be_constructed_with_http2
    s = Requests::Session.new(http2: true)
    assert_instance_of Requests::Http2Adapter, s.send(:adapter_for, 'https://example.com')
  end
  def test_http2_bang_swaps_the_default_https_adapter
    s = Requests::Session.new
    s.http2!
    assert_instance_of Requests::Http2Adapter, s.send(:adapter_for, 'https://example.com')
  end
  def test_pick_adapter_honors_per_call_override
    s = Requests::Session.new
    adapter = s.send(:pick_adapter, 'https://example.com', true)
    assert_instance_of Requests::Http2Adapter, adapter
    assert_same adapter, s.send(:pick_adapter, 'https://example.com', true)
  end
end

class TrustEnvTest < Minitest::Test
  def test_env_proxies_reads_standard_vars
    with_env('HTTPS_PROXY' => 'http://proxy.local:8080', 'NO_PROXY' => nil) do
      assert_equal({ 'https' => 'http://proxy.local:8080' }, Requests::Utils.env_proxies('https://example.com'))
    end
  end
  def test_env_proxies_respects_no_proxy_suffix_match
    with_env('HTTPS_PROXY' => 'http://proxy.local:8080', 'NO_PROXY' => 'example.com') do
      assert_equal({}, Requests::Utils.env_proxies('https://api.example.com'))
    end
  end
  def test_session_effective_proxies_falls_back_to_env_when_trusted
    s = Requests::Session.new
    with_env('HTTPS_PROXY' => 'http://proxy.local:8080', 'NO_PROXY' => nil) do
      assert_equal({ 'https' => 'http://proxy.local:8080' }, s.send(:effective_proxies, 'https://example.com', nil))
    end
  end
  def test_session_effective_proxies_ignores_env_when_untrusted
    s = Requests::Session.new
    s.trust_env = false
    with_env('HTTPS_PROXY' => 'http://proxy.local:8080') do
      assert_equal({}, s.send(:effective_proxies, 'https://example.com', nil))
    end
  end
  private
  def with_env(vars)
    prev = vars.keys.to_h { |k| [k, ENV[k]] }
    vars.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
    yield
  ensure
    prev.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
  end
end

class RetryAfterTest < Minitest::Test
  def test_http_adapter_retry_delay_prefers_retry_after_header
    a = Requests::HTTPAdapter.new
    fake = Object.new
    def fake.[](k); k == 'retry-after' ? '3' : nil; end
    assert_equal 3, a.send(:retry_delay, fake, 1)
  end
  def test_http_adapter_retry_delay_falls_back_to_backoff
    a = Requests::HTTPAdapter.new(backoff_factor: 0.25)
    fake = Object.new
    def fake.[](_k); nil; end
    assert_in_delta 0.75, a.send(:retry_delay, fake, 3), 0.001
  end
end

class ApiBangMethodsTest < Minitest::Test
  def test_module_level_bang_methods_exist
    %i[get! post! put! patch! delete! head! options!].each do |m|
      assert_respond_to Requests, m
    end
  end
  def test_session_bang_methods_exist
    s = Requests::Session.new
    %i[get! post! put! patch! delete! head! options!].each do |m|
      assert_respond_to s, m
    end
  end
end
