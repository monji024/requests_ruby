# frozen_string_literal: true

require 'net/http'
require 'openssl'
require 'uri'
require 'zlib'
require 'stringio'

module Requests
  class HTTPAdapter
    METHS = {
      'GET' => Net::HTTP::Get,
      'POST' => Net::HTTP::Post,
      'PUT' => Net::HTTP::Put,
      'PATCH' => Net::HTTP::Patch,
      'DELETE' => Net::HTTP::Delete,
      'HEAD' => Net::HTTP::Head,
      'OPTIONS' => Net::HTTP::Options}.freeze
    attr_accessor :max_retries, :backoff_factor
    def initialize(max_retries: 0, backoff_factor: 0)
      @max_retries = max_retries
      @backoff_factor = backoff_factor
    end
    def send_once(meth, url, hdrs, body, timeout, proxies, verify, cert, auth)
      attempt = 0
      begin
        do_send(meth, url, hdrs, body, timeout, proxies, verify, cert, auth)
      rescue Requests::ConnectionError, Requests::ConnectTimeout => e
        attempt += 1
        if attempt <= @max_retries && idempotent?(meth)
          sleep(@backoff_factor * attempt) if @backoff_factor.to_f > 0
          retry
        end
        raise e
      end
    end
    def decode_body(net_resp)
      raw = net_resp.body
      return '' if raw.nil?
      case net_resp['content-encoding'].to_s.downcase
      when 'gzip', 'x-gzip'
        Zlib::GzipReader.new(StringIO.new(raw)).read
      when 'deflate'
        begin
          Zlib::Inflate.inflate(raw)
        rescue Zlib::DataError
          Zlib::Inflate.new(-Zlib::MAX_WBITS).inflate(raw)
        end
      else
        raw
      end
    rescue Zlib::Error => e
      raise Requests::ContentDecodingError, "couldn't decode response body: #{e.message}"
    end
    private
    def idempotent?(meth)
      %w[GET HEAD OPTIONS PUT DELETE].include?(meth.to_s.upcase)
    end
    def do_send(meth, url, hdrs, body, timeout, proxies, verify, cert, auth)
      u = URI.parse(url)
      auth.call(hdrs) if auth.respond_to?(:call) && !auth.is_a?(Requests::DigestAuth)
      popt = proxy_opts(u, proxies)
      open_t, read_t = split_timeout(timeout)
      http = Net::HTTP.new(u.host, u.port, *popt)
      configure_ssl(http, u, verify, cert)
      http.open_timeout = open_t if open_t
      http.read_timeout = read_t if read_t
      begin
        http.start do |h|
          klass = METHS[meth] || Net::HTTP::Get
          req = klass.new(u.request_uri)
          hdrs.each { |k, v| req[k] = v }
          req.body = body if body
          h.request(req)
        end
      rescue Net::OpenTimeout
        raise Requests::ConnectTimeout, "connect timeout: #{url}"
      rescue Net::ReadTimeout
        raise Requests::ReadTimeout, "read timeout: #{url}"
      rescue OpenSSL::SSL::SSLError => e
        raise Requests::SSLError, e.message
      rescue SocketError, Errno::ECONNREFUSED, Errno::EHOSTUNREACH, Errno::ETIMEDOUT, Errno::ECONNRESET => e
        raise Requests::ConnectionError, e.message
      end
    end
    def configure_ssl(http, uri, verify, cert)
      return unless uri.scheme == 'https'
      http.use_ssl = true
      if verify == false
        http.verify_mode = OpenSSL::SSL::VERIFY_NONE
      else
        http.verify_mode = OpenSSL::SSL::VERIFY_PEER
        http.ca_file = verify.is_a?(String) ? verify : Requests::CA_FILE
      end
      return unless cert
      http.cert = OpenSSL::X509::Certificate.new(File.read(cert[0]))
      http.key = OpenSSL::PKey::RSA.new(File.read(cert[1]))
    end
    def proxy_opts(uri, proxies)
      return [] unless proxies && !proxies.empty?
      proxy_url = proxies[uri.scheme] || proxies[uri.scheme.to_sym]
      return [] unless proxy_url
      pu = URI.parse(proxy_url)
      [pu.host, pu.port, pu.user, pu.password]
    end
    def split_timeout(t)
      case t
      when nil then [nil, nil]
      when Array then [t[0], t[1]]
      else [t, t]
      end
    end
  end
end
