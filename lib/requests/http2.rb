# frozen_string_literal: true

require 'socket'
require 'openssl'
require 'uri'
require 'zlib'
require 'timeout'
require 'time'

module Requests
  class Http2Response
    def initialize(header_pairs, body)
      @status = nil
      @fields = Hash.new { |h, k| h[k] = [] }
      @headers = CIHash.new
      header_pairs.each do |k, v|
        if k == ':status'
          @status = v
        else
          @fields[k.downcase] << v
          @headers[k] = v
        end
      end
      @body = body
    end
    def code
      @status
    end
    def message
      (Requests::STATUS_CODES[@status.to_i] || :unknown).to_s.split('_').map(&:capitalize).join(' ')
    end
    def [](k)
      @headers[k]
    end
    def each_header
      return enum_for(:each_header) unless block_given?
      @headers.each { |k, v| yield k, v }
    end
    def get_fields(name)
      f = @fields[name.to_s.downcase]
      f.empty? ? nil : f
    end
    def body
      @body
    end
  end

  class Http2Connection
    TYPE_DATA = 0x0
    TYPE_HEADERS = 0x1
    TYPE_PRIORITY = 0x2
    TYPE_RST_STREAM = 0x3
    TYPE_SETTINGS = 0x4
    TYPE_PUSH_PROMISE = 0x5
    TYPE_PING = 0x6
    TYPE_GOAWAY = 0x7
    TYPE_WINDOW_UPDATE = 0x8
    TYPE_CONTINUATION = 0x9
    FLAG_END_STREAM = 0x1
    FLAG_ACK = 0x1
    FLAG_END_HEADERS = 0x4
    FLAG_PADDED = 0x8
    FLAG_PRIORITY = 0x20
    PREFACE = "PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n"
    DEFAULT_WINDOW = 65_535

    def initialize(socket)
      @socket = socket
      @next_stream_id = 1
      @encoder = HPACK::Encoder.new
      @decoder = HPACK::Decoder.new
      @send_window = DEFAULT_WINDOW
      @conn_recv_window = DEFAULT_WINDOW
      @peer_max_frame_size = 16_384
      @peer_initial_window = DEFAULT_WINDOW
      @streams = {}
      @closed = false
      handshake!
    end
    def alive?
      !@closed && !@socket.closed?
    end
    def close
      write_frame(TYPE_GOAWAY, 0, 0, [0, 0].pack('NN')) if alive?
    rescue StandardError
      nil
    ensure
      @closed = true
      @socket.close unless @socket.closed?
    end
    def request(method, uri, header_list, body, io: nil, progress: nil)
      raise Requests::ConnectionError, 'http/2 connection is closed' unless alive?
      stream_id = @next_stream_id
      @next_stream_id += 2
      @streams[stream_id] = { send_window: @peer_initial_window, recv_window: DEFAULT_WINDOW }
      end_stream = body.nil? || body.to_s.empty?
      send_headers(stream_id, header_list, end_stream)
      send_body(stream_id, body) unless end_stream
      read_response(stream_id, io: io, progress: progress)
    ensure
      @streams.delete(stream_id) if stream_id
    end
    private
    def handshake!
      @socket.write(PREFACE)
      write_frame(TYPE_SETTINGS, 0, 0, '')
      loop do
        type, flags, sid, payload = read_frame
        case type
        when TYPE_SETTINGS
          if flags & FLAG_ACK == 0
            apply_settings(payload)
            write_frame(TYPE_SETTINGS, FLAG_ACK, 0, '')
          end
          break
        when TYPE_WINDOW_UPDATE
          apply_window_update(sid, payload)
        end
      end
    end
    def send_headers(stream_id, header_list, end_stream)
      blob = @encoder.encode(header_list)
      offset = 0
      first = true
      loop do
        chunk = blob.byteslice(offset, @peer_max_frame_size) || ''
        offset += chunk.bytesize
        last = offset >= blob.bytesize
        flags = 0
        flags |= FLAG_END_HEADERS if last
        flags |= FLAG_END_STREAM if last && end_stream
        write_frame(first ? TYPE_HEADERS : TYPE_CONTINUATION, flags, stream_id, chunk)
        first = false
        break if last
      end
    end
    def send_body(stream_id, body)
      pos = 0
      st = @streams[stream_id]
      body = body.dup.force_encoding(Encoding::BINARY)
      loop do
        avail = [st[:send_window], @send_window, @peer_max_frame_size].min
        if avail <= 0
          type, flags, sid, payload = read_frame
          dispatch_control_frame(type, flags, sid, payload)
          next
        end
        chunk = body.byteslice(pos, [avail, body.bytesize - pos].min)
        pos += chunk.bytesize
        st[:send_window] -= chunk.bytesize
        @send_window -= chunk.bytesize
        last = pos >= body.bytesize
        write_frame(TYPE_DATA, last ? FLAG_END_STREAM : 0, stream_id, chunk)
        break if last
      end
    end
    def read_response(stream_id, io: nil, progress: nil)
      header_blob = String.new(encoding: Encoding::BINARY)
      headers = nil
      body = io ? nil : String.new(encoding: Encoding::BINARY)
      decoder = nil
      total = 0
      content_length = nil
      done = false
      until done
        type, flags, sid, payload = read_frame
        case type
        when TYPE_HEADERS, TYPE_CONTINUATION
          next unless sid == stream_id || headers.nil?
          block = type == TYPE_HEADERS ? strip_header_padding(payload, flags) : payload
          header_blob << block
          if flags & FLAG_END_HEADERS != 0
            headers = @decoder.decode(header_blob)
            if io
              hdrs = CIHash.new
              headers.each { |k, v| hdrs[k] = v unless k == ':status' }
              decoder = stream_decoder(hdrs)
              content_length = hdrs['content-length']&.to_i
            end
          end
          done = true if sid == stream_id && flags & FLAG_END_STREAM != 0
        when TYPE_DATA
          if sid == stream_id
            chunk = strip_data_padding(payload, flags)
            update_recv_window(stream_id, payload.bytesize)
            if io
              piece = decoder == :raw ? chunk : decoder.inflate(chunk)
              io.write(piece)
              total += piece.bytesize
              progress.call(total, content_length) if progress
            else
              body << chunk
            end
          end
          done = true if sid == stream_id && flags & FLAG_END_STREAM != 0
        else
          dispatch_control_frame(type, flags, sid, payload)
          done = true if type == TYPE_RST_STREAM && sid == stream_id
        end
      end
      Http2Response.new(headers || [], body)
    end
    def dispatch_control_frame(type, flags, sid, payload)
      case type
      when TYPE_WINDOW_UPDATE
        apply_window_update(sid, payload)
      when TYPE_SETTINGS
        if flags & FLAG_ACK == 0
          apply_settings(payload)
          write_frame(TYPE_SETTINGS, FLAG_ACK, 0, '')
        end
      when TYPE_PING
        write_frame(TYPE_PING, FLAG_ACK, 0, payload) if flags & FLAG_ACK == 0
      when TYPE_GOAWAY
        @closed = true
      when TYPE_RST_STREAM
        raise Requests::ConnectionError, 'stream reset by server'
      when TYPE_PUSH_PROMISE
        psid = payload.byteslice(0, 4).unpack1('N') & 0x7fffffff
        write_frame(TYPE_RST_STREAM, 0, psid, [0x8].pack('N'))
      end
    end
    def apply_settings(payload)
      i = 0
      while i + 6 <= payload.bytesize
        id = payload.byteslice(i, 2).unpack1('n')
        val = payload.byteslice(i + 2, 4).unpack1('N')
        @peer_initial_window = val if id == 4
        @peer_max_frame_size = val if id == 5
        i += 6
      end
    end
    def apply_window_update(sid, payload)
      inc = payload.unpack1('N') & 0x7fffffff
      if sid == 0
        @send_window += inc
      else
        (@streams[sid] ||= { send_window: @peer_initial_window, recv_window: DEFAULT_WINDOW })[:send_window] += inc
      end
    end
    def update_recv_window(stream_id, n)
      st = @streams[stream_id]
      return unless st
      st[:recv_window] -= n
      @conn_recv_window -= n
      if st[:recv_window] < 32_768
        inc = DEFAULT_WINDOW - st[:recv_window]
        write_frame(TYPE_WINDOW_UPDATE, 0, stream_id, [inc].pack('N'))
        st[:recv_window] += inc
      end
      return unless @conn_recv_window < 32_768
      inc = DEFAULT_WINDOW - @conn_recv_window
      write_frame(TYPE_WINDOW_UPDATE, 0, 0, [inc].pack('N'))
      @conn_recv_window += inc
    end
    def stream_decoder(hdrs)
      case hdrs['content-encoding'].to_s.downcase
      when 'gzip', 'x-gzip' then Zlib::Inflate.new(32 + Zlib::MAX_WBITS)
      when 'deflate' then Zlib::Inflate.new
      else :raw
      end
    end
    def strip_header_padding(payload, flags)
      pos = 0
      padlen = 0
      if flags & FLAG_PADDED != 0
        padlen = payload.getbyte(0)
        pos += 1
      end
      pos += 5 if flags & FLAG_PRIORITY != 0
      payload.byteslice(pos, payload.bytesize - pos - padlen)
    end
    def strip_data_padding(payload, flags)
      return payload if flags & FLAG_PADDED == 0
      padlen = payload.getbyte(0)
      payload.byteslice(1, payload.bytesize - 1 - padlen)
    end
    def read_frame
      hdr = read_exactly(9)
      length = (hdr.getbyte(0) << 16) | (hdr.getbyte(1) << 8) | hdr.getbyte(2)
      type = hdr.getbyte(3)
      flags = hdr.getbyte(4)
      sid = hdr.byteslice(5, 4).unpack1('N') & 0x7fffffff
      payload = length.positive? ? read_exactly(length) : ''
      [type, flags, sid, payload]
    end
    def write_frame(type, flags, stream_id, payload)
      len = payload.bytesize
      hdr = [(len >> 16) & 0xff, (len >> 8) & 0xff, len & 0xff, type, flags].pack('C5') + [stream_id & 0x7fffffff].pack('N')
      @socket.write(hdr + payload)
    end
    def read_exactly(n)
      buf = String.new(encoding: Encoding::BINARY)
      while buf.bytesize < n
        chunk = @socket.read(n - buf.bytesize)
        raise Requests::ConnectionError, 'connection closed by peer' if chunk.nil?
        buf << chunk
      end
      buf
    end
  end

  class Http2Adapter
    attr_accessor :max_retries, :backoff_factor, :status_forcelist
    def initialize(max_retries: 0, backoff_factor: 0, status_forcelist: [])
      @max_retries = max_retries
      @backoff_factor = backoff_factor
      @status_forcelist = status_forcelist
      @pool = {}
      @alpn = {}
      @fallback = HTTPAdapter.new(max_retries: max_retries, backoff_factor: backoff_factor, status_forcelist: status_forcelist)
    end
    def send_once(meth, url, hdrs, body, timeout, proxies, verify, cert, auth)
      u = URI.parse(url)
      sync_fallback!
      return @fallback.send_once(meth, url, hdrs, body, timeout, proxies, verify, cert, auth) unless usable?(u, proxies)
      conn = conn_for(u, verify, cert, timeout)
      return @fallback.send_once(meth, url, hdrs, body, timeout, proxies, verify, cert, auth) if conn == :http1
      attempt = 0
      loop do
        begin
          auth.call(hdrs) if auth.respond_to?(:call) && !auth.is_a?(Requests::DigestAuth)
          resp = perform(conn, meth, u, hdrs, body, timeout)
          if @status_forcelist.include?(resp.code.to_i) && attempt < @max_retries
            attempt += 1
            sleep(retry_delay(resp, attempt))
            conn = conn_for(u, verify, cert, timeout)
            next
          end
          return resp
        rescue Requests::ConnectionError, Requests::ConnectTimeout => e
          drop_conn(u)
          attempt += 1
          raise e unless attempt <= @max_retries && idempotent?(meth)
          sleep(@backoff_factor * attempt) if @backoff_factor.to_f > 0
          conn = conn_for(u, verify, cert, timeout)
          return @fallback.send_once(meth, url, hdrs, body, timeout, proxies, verify, cert, auth) if conn == :http1
        end
      end
    end
    def stream_to(meth, url, hdrs, body, timeout, proxies, verify, cert, auth, io, chunk_size: 65_536, progress: nil)
      u = URI.parse(url)
      sync_fallback!
      unless usable?(u, proxies)
        return @fallback.stream_to(meth, url, hdrs, body, timeout, proxies, verify, cert, auth, io, chunk_size: chunk_size, progress: progress)
      end
      conn = conn_for(u, verify, cert, timeout)
      if conn == :http1
        return @fallback.stream_to(meth, url, hdrs, body, timeout, proxies, verify, cert, auth, io, chunk_size: chunk_size, progress: progress)
      end
      auth.call(hdrs) if auth.respond_to?(:call) && !auth.is_a?(Requests::DigestAuth)
      begin
        header_list = build_headers(meth, u, hdrs)
        _open_t, read_t = split_timeout(timeout)
        with_timeout(read_t) { conn.request(meth, u, header_list, body, io: io, progress: progress) }
      rescue Requests::ConnectionError, Requests::ConnectTimeout => e
        drop_conn(u)
        raise e
      end
    end
    def decode_body(net_resp)
      @fallback.decode_body(net_resp)
    end
    def close_pool
      @pool.each_value { |c| c.close }
      @pool.clear
      @fallback.close_pool
    end
    private
    def perform(conn, meth, u, hdrs, body, timeout)
      header_list = build_headers(meth, u, hdrs)
      _open_t, read_t = split_timeout(timeout)
      with_timeout(read_t) { conn.request(meth, u, header_list, body) }
    end
    def with_timeout(read_t, &blk)
      return blk.call unless read_t
      ::Timeout.timeout(read_t, Requests::ReadTimeout, &blk)
    end
    def sync_fallback!
      @fallback.max_retries = @max_retries
      @fallback.backoff_factor = @backoff_factor
      @fallback.status_forcelist = @status_forcelist
    end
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
    def usable?(u, proxies)
      return false unless u.scheme == 'https'
      return false if proxies && !proxies.empty? && (proxies[u.scheme] || proxies[u.scheme.to_sym])
      true
    end
    def build_headers(meth, u, hdrs)
      port = u.port && u.port != 443 ? ":#{u.port}" : ''
      list = [[':method', meth.to_s.upcase], [':scheme', 'https'], [':path', u.request_uri], [':authority', "#{u.host}#{port}"]]
      hdrs.each { |k, v| list << [k.to_s, v.to_s] unless k.to_s.downcase == 'host' }
      list
    end
    def key_for(u)
      "#{u.host}:#{u.port}"
    end
    def conn_for(u, verify, cert, timeout)
      k = key_for(u)
      cached = @pool[k]
      return cached if cached && cached.alive?
      @pool.delete(k)
      return :http1 if @alpn[k] == 'http1'
      sock = open_tls(u, verify, cert, timeout)
      if sock.alpn_protocol == 'h2'
        @alpn[k] = 'h2'
        @pool[k] = Http2Connection.new(sock)
      else
        @alpn[k] = 'http1'
        sock.close rescue nil
        :http1
      end
    end
    def drop_conn(u)
      c = @pool.delete(key_for(u))
      c.close if c
    end
    def open_tls(u, verify, cert, timeout)
      open_t, _read_t = split_timeout(timeout)
      tcp = open_t ? Socket.tcp(u.host, u.port, connect_timeout: open_t) : Socket.tcp(u.host, u.port)
      ctx = OpenSSL::SSL::SSLContext.new
      ctx.alpn_protocols = ['h2', 'http/1.1']
      if verify == false
        ctx.verify_mode = OpenSSL::SSL::VERIFY_NONE
      else
        ctx.verify_mode = OpenSSL::SSL::VERIFY_PEER
        ctx.ca_file = verify.is_a?(String) ? verify : Requests::CA_FILE
      end
      if cert
        ctx.cert = OpenSSL::X509::Certificate.new(File.read(cert[0]))
        ctx.key = OpenSSL::PKey::RSA.new(File.read(cert[1]))
      end
      ssl = OpenSSL::SSL::SSLSocket.new(tcp, ctx)
      ssl.hostname = u.host
      ssl.sync_close = true
      ssl.connect
      ssl
    rescue Errno::ETIMEDOUT, IO::TimeoutError
      raise Requests::ConnectTimeout, "connect timeout: #{u}"
    rescue OpenSSL::SSL::SSLError => e
      raise Requests::SSLError, e.message
    rescue SocketError, Errno::ECONNREFUSED, Errno::EHOSTUNREACH, Errno::ECONNRESET => e
      raise Requests::ConnectionError, e.message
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
