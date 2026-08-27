# frozen_string_literal: true

require 'json'

module Requests
  CA_FILE = ENV.fetch('REQUESTS_CA_FILE', File.expand_path('cacert.pem', __dir__))
end

require_relative 'requests/version'
require_relative 'requests/exceptions'
require_relative 'requests/status_codes'
require_relative 'requests/structures'
require_relative 'requests/cookies'
require_relative 'requests/auth'
require_relative 'requests/utils'
require_relative 'requests/models'
require_relative 'requests/adapters'
require_relative 'requests/hpack'
require_relative 'requests/http2'
require_relative 'requests/sessions'
require_relative 'requests/api'
