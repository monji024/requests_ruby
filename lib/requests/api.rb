# frozen_string_literal: true

module Requests
  def self.request(method, url, **kw)
    Session.new.request(method, url, **kw)
  end
  def self.get(url, **kw); request('GET', url, **kw); end
  def self.post(url, **kw); request('POST', url, **kw); end
  def self.put(url, **kw); request('PUT', url, **kw); end
  def self.patch(url, **kw); request('PATCH', url, **kw); end
  def self.delete(url, **kw); request('DELETE', url, **kw); end
  def self.options(url, **kw); request('OPTIONS', url, **kw); end
  def self.head(url, **kw)
    kw[:allow_redirects] = kw.fetch(:allow_redirects, false)
    request('HEAD', url, **kw)
  end
  def self.get!(url, **kw); get(url, **kw).raise_for_status; end
  def self.post!(url, **kw); post(url, **kw).raise_for_status; end
  def self.put!(url, **kw); put(url, **kw).raise_for_status; end
  def self.patch!(url, **kw); patch(url, **kw).raise_for_status; end
  def self.delete!(url, **kw); delete(url, **kw).raise_for_status; end
  def self.head!(url, **kw); head(url, **kw).raise_for_status; end
  def self.options!(url, **kw); options(url, **kw).raise_for_status; end
  def self.session(**kw)
    Session.new(**kw)
  end
  def self.download(url, to:, **kw)
    Session.new.download(url, to: to, **kw)
  end
end
