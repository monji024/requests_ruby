# frozen_string_literal: true

require 'base64'
require 'digest/md5'
require 'securerandom'

module Requests
  module AuthBase
    def call(_headers)
      raise NotImplementedError, 'subclass must implement #call'
    end
  end
  class BasicAuth
    include AuthBase
    def initialize(user, pass)
      @user = user
      @pass = pass
    end
    def call(hdrs)
      hdrs['Authorization'] = 'Basic ' + Base64.strict_encode64("#{@user}:#{@pass}")
    end
  end
  class BearerAuth
    include AuthBase
    def initialize(token)
      @token = token
    end
    def call(hdrs)
      hdrs['Authorization'] = "Bearer #{@token}"
    end
  end
  class DigestAuth
    include AuthBase
    def initialize(user, pass)
      @user = user
      @pass = pass
    end
    def call(hdrs, meth: nil, url: nil, prev_resp: nil)
      return unless prev_resp
      wa = prev_resp.headers['www-authenticate']
      return unless wa && wa =~ /\ADigest/
      pr = parse_challenge(wa)
      realm  = pr['realm']
      nonce  = pr['nonce']
      qop    = pr['qop']
      path   = URI.parse(url).request_uri
      ha1 = Digest::MD5.hexdigest("#{@user}:#{realm}:#{@pass}")
      ha2 = Digest::MD5.hexdigest("#{meth}:#{path}")
      if qop
        nc = '00000001'
        cnonce = SecureRandom.hex(8)
        response = Digest::MD5.hexdigest("#{ha1}:#{nonce}:#{nc}:#{cnonce}:#{qop}:#{ha2}")
        hdrs['Authorization'] =
          "Digest username=\"#{@user}\", realm=\"#{realm}\", nonce=\"#{nonce}\", " \
          "uri=\"#{path}\", qop=#{qop}, nc=#{nc}, cnonce=\"#{cnonce}\", response=\"#{response}\""
      else
        response = Digest::MD5.hexdigest("#{ha1}:#{nonce}:#{ha2}")
        hdrs['Authorization'] =
          "Digest username=\"#{@user}\", realm=\"#{realm}\", nonce=\"#{nonce}\", " \
          "uri=\"#{path}\", response=\"#{response}\""
      end
    end
    private
    def parse_challenge(www_authenticate)
      pr = {}
      www_authenticate.sub(/\ADigest\s*/, '').split(',').each do |pair|
        k, v = pair.strip.split('=', 2)
        next unless k
        pr[k] = v.to_s.gsub('"', '')
      end
      pr
    end
  end
end
