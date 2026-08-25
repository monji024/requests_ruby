# frozen_string_literal: true

module Requests
  class CIHash
    include Enumerable
    def initialize(h = nil)
      @d = {}
      h && h.each { |k, v| self[k] = v }
    end
    def []=(k, v)
      @d[k.to_s.downcase] = [k.to_s, v]
      v
    end
    def [](k)
      e = @d[k.to_s.downcase]
      e ? e[1] : nil
    end
    def key?(k)
      @d.key?(k.to_s.downcase)
    end
    alias_method :include?, :key?
    alias_method :has_key?, :key?
    def delete(k)
      e = @d.delete(k.to_s.downcase)
      e ? e[1] : nil
    end
    def each
      return enum_for(:each) unless block_given?
      @d.each_value { |k, v| yield k, v }
    end
    def keys
      @d.values.map(&:first)
    end
    def to_h
      h = {}
      @d.each_value { |k, v| h[k] = v }
      h
    end
    def empty?
      @d.empty?
    end
    def size
      @d.size
    end
    def merge!(o)
      o&.each { |k, v| self[k] = v }
      self
    end
    def inspect
      to_h.inspect
    end
  end
  CaseInsensitiveDict = CIHash
end
