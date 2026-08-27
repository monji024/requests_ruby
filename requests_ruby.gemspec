# frozen_string_literal: true

require_relative 'lib/requests/version'

Gem::Specification.new do |s|
  s.name        = 'requests_ruby'
  s.version     = Requests::VERSION
  s.summary     = 'Requests is a simple, yet elegant, HTTP library.'
  s.description = 'A stdlib-only Ruby HTTP client modeled after python\'s requests library. ' \
                  'Sessions, cookies, redirects, auth (Basic/Bearer/Digest), multipart uploads, ' \
                  'streaming responses, hooks, and a friendly exception hierarchy - no external gems required.'
  s.authors     = ['monji024']
  s.license     = 'MIT'
  s.homepage    = 'https://github.com/monji024/requests_ruby'
  s.metadata = {
    'homepage_uri' => s.homepage,
    'source_code_uri' => s.homepage,
    'changelog_uri' => "#{s.homepage}/blob/main/CHANGELOG.md",
    'bug_tracker_uri' => "#{s.homepage}/issues",
    'documentation_uri' => "https://rubydoc.info/gems/requests_ruby" 
  }

  s.files                 = Dir['lib/**/*', 'README.md', 'LICENSE', 'CHANGELOG.md']
  s.require_paths         = ['lib']
  s.required_ruby_version = '>= 2.7'

  s.add_development_dependency 'minitest', '~> 5.0'
end
