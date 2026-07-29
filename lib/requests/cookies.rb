# frozen_string_literal: true

module Requests
  class Jar
    include Enumerable
    def initialize
      @c = {}
    end
    def [](n)
      @c[n]
    end
    def []=(n, v)
      @c[n] = v
    end
    def get(name, default = nil)
      @c.fetch(name, default)
    end
    def set(name, value)
      @c[name] = value
      self
    end
    def delete(name)
      @c.delete(name)
    end
    def clear
      @c.clear
    end
    def to_h
      @c.dup
    end
    def to_a
      @c.to_a
    end
    def each(&b)
      @c.each(&b)
    end
    def empty?
      @c.empty?
    end
    def to_header
      @c.map { |k, v| "#{k}=#{v}" }.join('; ')
    end
    def update(net_resp)
      lines = net_resp.get_fields('set-cookie') || []
      lines.each do |l|
        kv = l.split(';').first
        next unless kv
        k, v = kv.split('=', 2)
        next unless k
        @c[k.strip] = v.to_s.strip
      end
    end
  end
  CookieJar = Jar
end
