# frozen_string_literal: true

require 'test_helper'
require 'capybara/minitest'

Capybara.default_driver = :playwright
Capybara.javascript_driver = :playwright
Capybara.default_max_wait_time = 5

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  driven_by :playwright, screen_size: [1400, 900], options: {
    browser_type: :chromium,
    channel: ENV['PLAYWRIGHT_CHANNEL'],
    playwright_cli_executable_path: "npx --yes playwright@#{Playwright::COMPATIBLE_PLAYWRIGHT_VERSION}",
    headless: ENV['HEADLESS'] != 'false'
  }.compact

  include FactoryBot::Syntax::Methods
  include StubHelper

  setup do
    WebMock.disable_net_connect!(allow_localhost: true)
    stub_user_request(any_auth: true)
    stub_notifications_request
    stub_comments_requests
    stub_repository_request
  end

  def sign_in_as(user)
    OmniAuth.config.mock_auth[:github].uid = user.github_id
    OmniAuth.config.mock_auth[:github].info = { 'nickname' => user.github_login }
    OmniAuth.config.mock_auth[:github].credentials.token = user.access_token

    User.any_instance.stubs(:sync_notifications)
    visit '/auth/github/callback'
    assert_text 'Inbox'
  end

  def toggle_notification_checkbox(notification_id)
    find("#notification-#{notification_id} .notification-checkbox input").click
  end

  def toggle_select_all
    find('.js-select_all').click
  end
end
