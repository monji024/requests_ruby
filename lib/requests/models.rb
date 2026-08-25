# frozen_string_literal: true

require 'json'

module Requests
  class PreparedRequest
    attr_reader :method, :url, :headers, :body
    def initialize(method:, url:, headers: nil, body: nil)
      @method = method
      @url = url
      @headers = headers
      @body = body
    end
    def [](key)
      case key.to_sym
      when :method then @method
      when :url then @url
      when :headers then @headers
      when :body then @body
      end
    end
    def to_h
      { method: @method, url: @url, headers: @headers, body: @body }
    end
  end
  class Response
    attr_accessor :status_code, :headers, :raw_body, :url, :history,
                  :elapsed, :request, :cookies, :encoding, :reason
    def initialize
      @history = []
    end
    def ok?
      status_code.to_i < 400
    end
    alias_method :ok, :ok?
    def status
      status_code
    end
    def redirect?
      [301, 302, 303, 307, 308].include?(status_code)
    end
    alias_method :is_redirect?, :redirect?
    def permanent_redirect?
      [301, 308].include?(status_code)
    end
    alias_method :is_permanent_redirect?, :permanent_redirect?
    def client_error?
      status_code.to_i.between?(400, 499)
    end
    def server_error?
      status_code.to_i >= 500
    end
    def content
      raw_body
    end
    def text
      enc = encoding || 'UTF-8'
      s = raw_body.to_s.dup
      begin
        s.force_encoding(enc).encode('UTF-8', invalid: :replace, undef: :replace)
      rescue ArgumentError, Encoding::ConverterNotFoundError
        s.force_encoding('UTF-8')
      end
    end
    def json(**kw)
      JSON.parse(text, **kw)
    rescue JSON::ParserError => e
      raise Requests::JSONDecodeError.new(build_json_error_message(e), response: self)
    end
    def raise_for_status
      return self if ok?
      kind = status_code.to_i >= 500 ? 'Server' : 'Client'
      msg = "#{status_code} #{kind} Error: #{reason} for url: #{url}"
      raise Requests::HTTPError.new(msg, response: self)
    end
    alias_method :raise_for_status!, :raise_for_status

    def iter_lines(chunk: nil)
      return enum_for(:iter_lines, chunk: chunk) unless block_given?
      text.each_line { |l| yield l.chomp }
    end

    def iter_content(chunk_size: 1024)
      return enum_for(:iter_content, chunk_size: chunk_size) unless block_given?
      s = content.to_s
      i = 0
      while i < s.bytesize
        yield s.byteslice(i, chunk_size)
        i += chunk_size
      end
    end
    def save_to(path)
      File.open(path, 'wb') { |f| f.write(raw_body.to_s.dup.force_encoding(Encoding::ASCII_8BIT)) }
      path
    end

    def apparent_encoding
      encoding
    end
    def links
      Requests::Utils.parse_header_links(headers['link'])
    end
    private
    def build_json_error_message(err)
      body_preview = Requests::Utils.truncate(text, 200)
      if Requests::Utils.looks_like_html?(text)
        "expected JSON but got an HTML page back (status #{status_code} from #{url}). " \
          "you probably hit an error page or got redirected somewhere unexpected, " \
          "not the JSON endpoint you meant to call. body starts with: #{body_preview.inspect}"
      elsif text.to_s.strip.empty?
        "expected JSON but the response body was empty (status #{status_code} from #{url})"
      else
        "couldn't parse response body as JSON (status #{status_code} from #{url}): " \
          "#{err.message}. body starts with: #{body_preview.inspect}"
      end
    end
  end
end
