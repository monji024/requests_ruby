# frozen_string_literal: true

module Requests
  module Timeoutable; end
  class RequestException < StandardError
    attr_reader :response, :request
    def initialize(msg = nil, response: nil, request: nil)
      @response = response
      @request = request
      super(msg || 'request error')
    end
  end

  class InvalidJSONError < RequestException
  end
  class JSONDecodeError < InvalidJSONError
  end
  class HTTPError < RequestException
  end
  class ConnectionError < RequestException
  end
  class ProxyError < ConnectionError
  end
  class SSLError < ConnectionError
  end
  class Timeout < RequestException
    include Timeoutable
  end
  class ConnectTimeout < ConnectionError
    include Timeoutable
  end
  class ReadTimeout < Timeout
  end
  class URLRequired < RequestException
  end
  class TooManyRedirects < RequestException
  end
  class MissingSchema < RequestException
  end
  class InvalidSchema < RequestException
  end
  class InvalidURL < RequestException
  end
  class InvalidProxyURL < InvalidURL
  end
  class ChunkedEncodingError < RequestException
  end
  class ContentDecodingError < RequestException
  end
  class StreamConsumedError < RequestException
  end
  class InvalidHeader < RequestException
  end
  class RetryError < RequestException
  end
end
