# frozen_string_literal: true

require 'uri'

module Requests
  module Utils
    module_function
    def default_headers
      CIHash.new(
        'User-Agent' => default_user_agent,
        'Accept' => '*/*',
        'Accept-Encoding' => 'gzip, deflate'
      )
    end

    def default_user_agent
      "requests_ruby/#{Requests::VERSION}"
    end
    def parse_header_links(value)
      return {} if value.nil? || value.empty?
      out = {}
      value.split(',').each do |part|
        seg = part.split(';')
        url = seg.shift.to_s.strip.gsub(/[<>]/, '')
        attrs = {}
        rel = nil
        seg.each do |a|
          k, v = a.strip.split('=', 2)
          next unless k
          v = v.to_s.gsub('"', '')
          attrs[k] = v
          rel = v if k == 'rel'
        end
        out[rel] = attrs.merge('url' => url)
      end
      out
    end
    def guess_filename(obj, fallback)
      return File.basename(obj.path) if obj.respond_to?(:path) && obj.path
      fallback.to_s
    end
    def encoding_from_headers(headers)
      ct = headers['content-type']
      return 'UTF-8' unless ct
      m = ct.match(/charset=([\w\-]+)/i)
      m ? m[1] : 'UTF-8'
    end
    def truncate(str, length = 200)
      s = str.to_s
      return s if s.length <= length
      "#{s[0, length]}... (#{s.length} chars total)"
    end
    def looks_like_html?(str)
      !!(str.to_s.lstrip =~ /\A(<!DOCTYPE html|<html)/i)
    end
    def env_proxies(url)
      host = URI.parse(url).host.to_s
      no_proxy = ENV['NO_PROXY'] || ENV['no_proxy']
      if no_proxy
        list = no_proxy.split(',').map { |s| s.strip.downcase }.reject(&:empty?)
        return {} if list.include?('*') || list.any? { |p| host.downcase == p || host.downcase.end_with?(".#{p.sub(/\A\./, '')}") }
      end
      out = {}
      http = ENV['HTTP_PROXY'] || ENV['http_proxy']
      https = ENV['HTTPS_PROXY'] || ENV['https_proxy']
      out['http'] = http if http && !http.empty?
      out['https'] = https if https && !https.empty?
      out
    rescue URI::InvalidURIError
      {}
    end
  end
end
