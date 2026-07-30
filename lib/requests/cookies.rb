# frozen_string_literal: true

require 'time'
require 'json'

module Requests
  class Jar
    include Enumerable
    Ck = Struct.new(:name, :value, :domain, :path, :secure, :http_only, :expires)

    def initialize
      @s = {}
    end
    def [](n)
      e = @s.values.reverse.find { |c| c.name == n }
      e && e.value
    end
    def []=(n, v)
      set(n, v)
    end
    def get(name, default = nil)
      v = self[name]
      v.nil? ? default : v
    end
    def set(name, value, domain: '', path: '/', secure: false, http_only: false, expires: nil)
      @s[ck(domain, path, name)] = Ck.new(name, value, domain, path, secure, http_only, expires)
      self
    end
    alias_method :set_cookie, :set
    def delete(name)
      @s.delete_if { |_, c| c.name == name }
    end
    def clear
      @s.clear
    end
    def to_h
      h = {}
      @s.each_value { |c| h[c.name] = c.value }
      h
    end
    def to_a
      to_h.to_a
    end
    def each(&b)
      return enum_for(:each) unless block_given?
      @s.each_value { |c| yield c.name, c.value }
    end
    def all
      @s.values
    end
    def empty?
      @s.empty?
    end
    def for_url(url)
      u = safe_uri(url)
      now = Time.now
      @s.values.select do |c|
        next false if c.expires && c.expires < now
        next false if c.secure && u.scheme != 'https'
        h = u.host.to_s
        dm = c.domain.to_s.empty? || h == c.domain || h.end_with?(".#{c.domain}")
        pp = u.path.to_s
        pm = pp.empty? ? c.path == '/' : pp.start_with?(c.path)
        dm && pm
      end
    end
    def for_domain(host)
      @s.values.select { |c| c.domain.to_s.empty? || host.to_s == c.domain || host.to_s.end_with?(".#{c.domain}") }
    end
    def to_header(url = nil)
      list = url ? for_url(url) : @s.values.select { |c| !(c.expires && c.expires < Time.now) }
      list.map { |c| "#{c.name}=#{c.value}" }.join('; ')
    end
    def update(net_resp, url = nil)
      u = url ? safe_uri(url) : nil
      (net_resp.get_fields('set-cookie') || []).each do |line|
        parts = line.split(';').map(&:strip)
        kv = parts.shift
        next unless kv
        k, v = kv.split('=', 2)
        next unless k
        at = {}
        parts.each do |p|
          pk, pv = p.split('=', 2)
          at[pk.to_s.downcase] = pv
        end
        dom = at['domain'].to_s.sub(/\A\./, '')
        dom = u.host.to_s if dom.empty? && u
        exp = nil
        if at['max-age']
          exp = (Time.now + at['max-age'].to_i rescue nil)
        elsif at['expires']
          exp = (Time.parse(at['expires']) rescue nil)
        end
        set(k, v.to_s, domain: dom, path: at['path'] || '/', secure: at.key?('secure'),
            http_only: at.key?('httponly'), expires: exp)
      end
    end
    def save(path)
      data = @s.values.map do |c|
        { name: c.name, value: c.value, domain: c.domain, path: c.path, secure: c.secure,
          http_only: c.http_only, expires: c.expires && c.expires.iso8601 }
      end
      File.write(path, JSON.generate(data))
      path
    end
    def self.load(path)
      j = new
      arr = JSON.parse(File.read(path))
      arr.each do |c|
        j.set(c['name'], c['value'], domain: c['domain'].to_s, path: c['path'] || '/',
              secure: !!c['secure'], http_only: !!c['http_only'],
              expires: (c['expires'] ? Time.parse(c['expires']) : nil))
      end
      j
    end
    private
    def ck(domain, path, name)
      "#{domain}|#{path}|#{name}"
    end
    def safe_uri(url)
      URI.parse(url)
    rescue
      URI.parse('')
    end
  end
  CookieJar = Jar
end
