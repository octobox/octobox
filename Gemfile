source 'https://rubygems.org'
ruby '4.0.10'

gem 'railties', '8.1.4.1'
gem 'activerecord', '8.1.4.1'
gem 'actionpack', '8.1.4.1'
gem 'actionview', '8.1.4.1'
gem 'actioncable', '8.1.4.1'
gem 'bootstrap', '~> 5.3'
gem 'attr_encrypted', git: 'https://github.com/octobox/attr_encrypted.git', branch: 'rails-7'
gem 'pagy', '~> 9.4.0'
gem 'local_time', '2.1.0'
gem 'octicons_helper'
gem 'octokit'
gem 'omniauth-github', '2.0.1'
gem 'puma'
gem 'sassc-rails'
gem 'turbolinks'
gem 'typhoeus'
gem 'faraday', '>= 2'
gem 'faraday-retry'
gem 'faraday-typhoeus'
gem 'terser'
gem 'pg_search'
gem 'jbuilder'
gem 'rake', require: false
gem 'rgb'
gem 'sidekiq'
gem 'sidekiq-unique-jobs'
gem 'sidekiq-scheduler', require: false
gem 'rack-canonical-host'
gem 'sidekiq-status'
gem 'gemoji', '<4', require: false
gem 'bootsnap', require: false
gem 'bugsnag'
gem 'jwt'
gem 'oj'
gem 'ostruct'
gem 'yard', require: false
gem 'commonmarker', '3.0.1'
gem 'pg'
gem 'rexml'
gem 'omniauth-rails_csrf_protection'
gem 'psych'
gem 'nokogiri'
gem 'redis', '< 7' # actioncable pins redis to >= 4, < 6 in its subscription adapter
gem 'rack-cors'
gem 'benchmark'

group :development, :test do
  gem 'dotenv-rails'
  gem 'rails-controller-testing'
  gem 'active_record_query_trace'
end

group :test do
  gem 'factory_bot'
  gem 'webmock'
  gem 'mocha'
  gem 'timecop'
  gem 'capybara'
  gem 'capybara-playwright-driver'
  gem 'simplecov', require: false
end

group :development do
  gem 'web-console'
  gem 'listen'
  gem 'spring'
  gem 'brakeman'
  gem 'better_errors'
end

group :production do
  gem 'skylight', '~> 7.2.0'
  gem 'lograge'
  gem 'puma_worker_killer'
end
