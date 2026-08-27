# frozen_string_literal: true

require 'net/http'
require 'openssl'
require 'uri'
require 'zlib'
require 'stringio'
require 'time'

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
    attr_accessor :max_retries, :backoff_factor, :status_forcelist
    def initialize(max_retries: 0, backoff_factor: 0, status_forcelist: [])
      @max_retries = max_retries
      @backoff_factor = backoff_factor
      @status_forcelist = status_forcelist
      @pool = {}
    end
    def send_once(meth, url, hdrs, body, timeout, proxies, verify, cert, auth)
      attempt = 0
      loop do
        begin
          r = do_send(meth, url, hdrs, body, timeout, proxies, verify, cert, auth)
          if @status_forcelist.include?(r.code.to_i) && attempt < @max_retries
            attempt += 1
            sleep(retry_delay(r, attempt))
            next
          end
          return r
        rescue Requests::ConnectionError, Requests::ConnectTimeout => e
          attempt += 1
          raise e unless attempt <= @max_retries && idempotent?(meth)
          sleep(@backoff_factor * attempt) if @backoff_factor.to_f > 0
        end
      end
    end
    def close_pool
      @pool.each_value { |h| (h.finish if h.started?) rescue nil }
      @pool.clear
    end
    def stream_to(meth, url, hdrs, body, timeout, proxies, verify, cert, auth, io, chunk_size: 65536, progress: nil)
      u = URI.parse(url)
      auth.call(hdrs) if auth.respond_to?(:call) && !auth.is_a?(Requests::DigestAuth)
      open_t, read_t = split_timeout(timeout)
      http = conn_for(u, proxies, verify, cert, open_t, read_t)
      klass = METHS[meth] || Net::HTTP::Get
      req = klass.new(u.request_uri)
      hdrs.each { |k, v| req[k] = v }
      req.body = body if body
      net_resp = nil
      total = 0
      begin
        http.request(req) do |nr|
          net_resp = nr
          dec = stream_decoder(nr)
          nr.read_body do |chunk|
            piece = dec == :raw ? chunk : dec.inflate(chunk)
            io.write(piece)
            total += piece.bytesize
            progress.call(total, nr.content_length) if progress
          end
        end
      rescue Net::OpenTimeout
        drop_conn(u, proxies)
        raise Requests::ConnectTimeout, "connect timeout: #{url}"
      rescue Net::ReadTimeout
        drop_conn(u, proxies)
        raise Requests::ReadTimeout, "read timeout: #{url}"
      rescue OpenSSL::SSL::SSLError => e
        drop_conn(u, proxies)
        raise Requests::SSLError, e.message
      rescue EOFError, IOError, Errno::ECONNRESET, Errno::EPIPE, SocketError, Errno::ECONNREFUSED, Errno::EHOSTUNREACH, Errno::ETIMEDOUT => e
        drop_conn(u, proxies)
        raise Requests::ConnectionError, e.message
      end
      net_resp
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
    def retry_delay(resp, attempt)
      ra = resp['retry-after']
      if ra
        return ra.to_i if ra =~ /\A\d+\z/
        begin
          d = Time.httpdate(ra) - Time.now
          return d.positive? ? d : 0
        rescue ArgumentError
          nil
        end
      end
      @backoff_factor.to_f > 0 ? @backoff_factor * attempt : 0
    end
    def do_send(meth, url, hdrs, body, timeout, proxies, verify, cert, auth)
      u = URI.parse(url)
      auth.call(hdrs) if auth.respond_to?(:call) && !auth.is_a?(Requests::DigestAuth)
      open_t, read_t = split_timeout(timeout)
      http = conn_for(u, proxies, verify, cert, open_t, read_t)
      begin
        klass = METHS[meth] || Net::HTTP::Get
        req = klass.new(u.request_uri)
        hdrs.each { |k, v| req[k] = v }
        req.body = body if body
        http.request(req)
      rescue Net::OpenTimeout
        drop_conn(u, proxies)
        raise Requests::ConnectTimeout, "connect timeout: #{url}"
      rescue Net::ReadTimeout
        drop_conn(u, proxies)
        raise Requests::ReadTimeout, "read timeout: #{url}"
      rescue OpenSSL::SSL::SSLError => e
        drop_conn(u, proxies)
        raise Requests::SSLError, e.message
      rescue EOFError, IOError, Errno::ECONNRESET, Errno::EPIPE, SocketError, Errno::ECONNREFUSED, Errno::EHOSTUNREACH, Errno::ETIMEDOUT => e
        drop_conn(u, proxies)
        raise Requests::ConnectionError, e.message
      end
    end
    def conn_for(u, proxies, verify, cert, ot, rt)
      key = pool_key(u, proxies)
      h = @pool[key]
      if h && h.started?
        h.open_timeout = ot if ot
        h.read_timeout = rt if rt
        return h
      end
      popt = proxy_opts(u, proxies)
      h = Net::HTTP.new(u.host, u.port, *popt)
      configure_ssl(h, u, verify, cert)
      h.open_timeout = ot if ot
      h.read_timeout = rt if rt
      h.keep_alive_timeout = 30
      h.start
      @pool[key] = h
      h
    end
    def drop_conn(u, proxies)
      key = pool_key(u, proxies)
      h = @pool.delete(key)
      (h.finish if h && h.started?) rescue nil
    end
    def pool_key(u, proxies)
      p = proxy_opts(u, proxies)
      "#{u.scheme}|#{u.host}|#{u.port}|#{p.join(',')}"
    end
    def stream_decoder(nr)
      case nr['content-encoding'].to_s.downcase
      when 'gzip', 'x-gzip' then Zlib::Inflate.new(32 + Zlib::MAX_WBITS)
      when 'deflate' then Zlib::Inflate.new
      else :raw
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
