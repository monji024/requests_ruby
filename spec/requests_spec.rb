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
