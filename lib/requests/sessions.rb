# frozen_string_literal: true

require 'securerandom'
require 'time'

module Requests
  class Session
    attr_accessor :headers, :cookies, :auth, :params, :proxies, :verify,
                  :cert, :max_redirects, :timeout, :retries, :backoff_factor
    def initialize
      @headers = Requests::Utils.default_headers
      @cookies = Jar.new
      @auth = nil
      @params = nil
      @proxies = {}
      @verify = true
      @cert = nil
      @max_redirects = 30
      @timeout = nil
      @retries = 0
      @backoff_factor = 0
      @hooks = { response: [] }
      @adapters = { 'https://' => HTTPAdapter.new, 'http://' => HTTPAdapter.new }
    end
    def hooks
      @hooks
    end
    def mount(prefix, adapter)
      @adapters[prefix] = adapter
      self
    end
    def get(url, **kw); request('GET', url, **kw); end
    def post(url, **kw); request('POST', url, **kw); end
    def put(url, **kw); request('PUT', url, **kw); end
    def patch(url, **kw); request('PATCH', url, **kw); end
    def delete(url, **kw); request('DELETE', url, **kw); end
    def options(url, **kw); request('OPTIONS', url, **kw); end
    def head(url, **kw)
      kw[:allow_redirects] = kw.fetch(:allow_redirects, false)
      request('HEAD', url, **kw)
    end
    def get!(url, **kw); get(url, **kw).raise_for_status; end
    def post!(url, **kw); post(url, **kw).raise_for_status; end
    def close
      true
    end
    def request(method, url, params: nil, data: nil, json: nil, headers: nil, cookies: nil, files: nil,
                auth: nil, timeout: nil, allow_redirects: true, proxies: nil, verify: nil, stream: false,
                cert: nil, hooks: nil, retries: nil)
      validate_url!(url)
      use_auth = auth || @auth
      merged_params = merge_hash(@params, params)
      original_url = build_url(url, merged_params)
      original_host = URI.parse(original_url).host
      cur_url = original_url
      cur_method = method.to_s.upcase
      hist = []
      redirs = 0
      body, content_type = build_body(data: data, json: json, files: files)
      loop do
        hdrs = CIHash.new(@headers.to_h)
        hdrs.merge!(headers)
        hdrs['Content-Type'] = content_type if content_type && !hdrs.key?('content-type')
        hdrs.delete('Authorization') if redirs > 0 && URI.parse(cur_url).host != original_host
        jar = merge_jar(@cookies, cookies)
        hdrs['Cookie'] = jar.to_header unless jar.empty?
        adapter = adapter_for(cur_url)
        adapter.max_retries = retries.nil? ? @retries : retries
        adapter.backoff_factor = @backoff_factor
        t0 = Time.now
        net_resp = adapter.send_once(cur_method, cur_url, hdrs, body, timeout || @timeout,proxies || @proxies, verify.nil? ? @verify : verify,cert || @cert, use_auth)
        elapsed = Time.now - t0
        resp = to_response(adapter, net_resp, cur_url, elapsed, cur_method, hdrs, body)
        @cookies.update(net_resp)
        resp.cookies = @cookies
        if use_auth.is_a?(DigestAuth) && resp.status_code == 401 && redirs.zero? && hist.empty?
          use_auth.call(hdrs, meth: cur_method, url: cur_url, prev_resp: resp)
          t1 = Time.now
          net_resp = adapter.send_once(cur_method, cur_url, hdrs, body, timeout || @timeout,proxies || @proxies, verify.nil? ? @verify : verify,cert || @cert, nil)
          resp = to_response(adapter, net_resp, cur_url, Time.now - t1, cur_method, hdrs, body)
          @cookies.update(net_resp)
          resp.cookies = @cookies
        end
        hist << resp
        if allow_redirects && resp.redirect? && resp.headers['location']
          redirs += 1
          raise Requests::TooManyRedirects, "too many redirects: #{url}" if redirs > @max_redirects
          cur_url = URI.join(cur_url, resp.headers['location']).to_s
          if resp.status_code == 303 || ([301, 302].include?(resp.status_code) && cur_method == 'POST')
            cur_method = 'GET'
            body = nil
          end
          next
        end
        resp.history = hist[0..-2]
        run_hooks(resp, hooks)
        return resp
      end
    end
    private
    def run_hooks(resp, per_request_hooks)
      all = Array(@hooks[:response]) + Array(per_request_hooks && per_request_hooks[:response])
      all.each { |h| h.call(resp) }
    end
    def validate_url!(url)
      s = url.to_s
      raise Requests::MissingSchema, "invalid url, no scheme: #{url}" unless s.include?('://')
      raise Requests::InvalidSchema, "unsupported scheme: #{url}" unless s =~ %r{\Ahttps?://}
    end
    def adapter_for(url)
      match = @adapters.keys.select { |prefix| url.start_with?(prefix) }.max_by(&:length)
      match ? @adapters[match] : @adapters['https://']
    end
    def merge_hash(a, b)
      return b unless a
      return a unless b
      a.merge(b)
    end
    def merge_jar(session_jar, extra)
      j = Jar.new
      session_jar.each { |k, v| j[k] = v }
      extra&.each { |k, v| j[k] = v }
      j
    end
    def build_url(base, params)
      return base if params.nil? || (params.respond_to?(:empty?) && params.empty?)
      qs = build_qs(params)
      return base if qs.nil? || qs.empty?
      sep = base.include?('?') ? '&' : '?'
      base + sep + qs
    end

    def build_qs(p)
      case p
      when String then p
      when Hash
        parts = []
        p.each do |k, v|
          next if v.nil?
          if v.is_a?(Array)
            v.each { |vv| parts << "#{esc(k)}=#{esc(vv)}" }
          else
            parts << "#{esc(k)}=#{esc(v)}"
          end
        end
        parts.join('&')
      when Array
        p.map { |k, v| "#{esc(k)}=#{esc(v)}" }.join('&')
      else
        ''
      end
    end

    def esc(v)
      URI.encode_www_form_component(v.to_s)
    end
    def build_body(data: nil, json: nil, files: nil)
      if files
        build_multipart(data, files)
      elsif json
        [JSON.generate(json), 'application/json']
      elsif data.is_a?(Hash) || data.is_a?(Array)
        [build_qs(data), 'application/x-www-form-urlencoded']
      elsif data.is_a?(String)
        [data, nil]
      elsif data.respond_to?(:read)
        [data.read, nil]
      else
        [nil, nil]
      end
    end

    def build_multipart(data, files)
      boundary = "----RubyReq#{SecureRandom.hex(10)}"
      out = String.new(encoding: Encoding::ASCII_8BIT)
      (data || {}).each do |k, v|
        out << "--#{boundary}\r\n"
        out << "Content-Disposition: form-data; name=\"#{k}\"\r\n\r\n"
        out << v.to_s.dup.force_encoding(Encoding::ASCII_8BIT)
        out << "\r\n"
      end
      files.each do |field, val|
        fname, content, ctype = extract_file(field, val)
        out << "--#{boundary}\r\n"
        out << "Content-Disposition: form-data; name=\"#{field}\"; filename=\"#{fname}\"\r\n"
        out << "Content-Type: #{ctype}\r\n\r\n"
        out << content.to_s.dup.force_encoding(Encoding::ASCII_8BIT)
        out << "\r\n"
      end
      out << "--#{boundary}--\r\n"
      [out, "multipart/form-data; boundary=#{boundary}"]
    end

    def extract_file(field, val)
      if val.is_a?(Array)
        fname = val[0]
        content = val[1].respond_to?(:read) ? val[1].read : val[1].to_s
        ctype = val[2] || 'application/octet-stream'
        [fname, content, ctype]
      elsif val.respond_to?(:read)
        [Requests::Utils.guess_filename(val, field), val.read, 'application/octet-stream']
      else
        [field.to_s, val.to_s, 'application/octet-stream']
      end
    end

    def to_response(adapter, net_resp, url, elapsed, method, req_headers, req_body)
      r = Response.new
      r.status_code = net_resp.code.to_i
      rh = CIHash.new
      net_resp.each_header { |k, v| rh[k] = v }
      r.headers = rh
      r.raw_body = adapter.decode_body(net_resp)
      r.url = url
      r.elapsed = elapsed
      r.encoding = Requests::Utils.encoding_from_headers(rh)
      r.reason = net_resp.message
      r.request = PreparedRequest.new(method: method, url: url, headers: req_headers.to_h, body: req_body)
      r
    end
  end
end
