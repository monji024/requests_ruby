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
  def self.session
    Session.new
  end
  def self.download(url, to:, **kw)
    resp = get(url, **kw)
    resp.raise_for_status
    resp.save_to(to)
  end
end
