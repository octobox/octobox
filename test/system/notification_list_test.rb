# frozen_string_literal: true

require 'application_system_test_case'

class NotificationListTest < ApplicationSystemTestCase
  setup do
    @user = create(:user, disable_confirmations: true)
    @notification = create(:notification, user: @user, subject_title: 'Fix the widget')
    @unread_notification = create(:notification, user: @user, unread: true, subject_title: 'Update docs')
    @read_notification = create(:notification, user: @user, unread: false, subject_title: 'Old issue')
    sign_in_as(@user)
  end

  test 'notification table renders with notifications' do
    assert_selector 'table.js-table-notifications'
    assert_text 'Fix the widget'
    assert_text 'Update docs'
    assert_text 'Old issue'
  end

  test 'an authentication error has a dismiss button at the end of the alert' do
    visit '/auth/failure'
    alert = find('.alert', text: 'There was a problem authenticating with GitHub')
    close = alert.find('button[aria-label="Close"]')
    assert_equal 'absolute', close.evaluate_script('getComputedStyle(this).position')
    close.click
    assert_no_selector '.alert'
  end

  test 'unread notifications have active class' do
    row = find("#notification-#{@unread_notification.id}")
    assert_includes row[:class], 'active'
  end

  test 'read notifications do not have active class' do
    row = find("#notification-#{@read_notification.id}")
    refute_includes row[:class].split(' '), 'active'
  end

  test 'mobile sidebar opens and closes on the inbox and documentation pages' do
    page.current_window.resize_to(390, 844)
    [root_path, documentation_path].each do |path|
      visit path
      page.execute_script("window.addEventListener('error', event => document.body.dataset.scriptError = event.message)")
      find('#sidebar_toggle').find('svg').click
      assert_selector '.flex-content.active'
      assert_selector 'button[aria-label="Toggle sidebar"][aria-expanded="true"]'
      find('#sidebar_toggle').click
      assert_no_selector '.flex-content.active'
      assert_no_selector 'body[data-script-error]'
    end
  ensure
    page.current_window.resize_to(1400, 900)
  end

  test 'sidebar inbox link is active by default' do
    within '.flex-sidebar' do
      assert_selector 'a.nav-link.active', text: 'Inbox'
    end
  end

  test 'sidebar archive link navigates to archive view' do
    within '.flex-sidebar' do
      click_link 'Archive'
    end
    assert_current_path(/archive=true/)
    within '.flex-sidebar' do
      assert_selector 'a.nav-link.active', text: 'Archive'
    end
  end

  test 'comment author opens a profile and the toggle independently collapses the body' do
    Octobox.stubs(:include_comments?).returns(true)
    subject = create(:subject, notifications: [@notification], comment_count: 1)
    comment = create(:comment, subject: subject, author: 'reviewer', body: 'Ready for review')
    profile_url = "#{Octobox.config.github_domain}/reviewer"
    page.driver.with_playwright_page do |tab|
      tab.context.route(profile_url, proc { |route| route.fulfill(body: 'Reviewer profile', contentType: 'text/html') }, times: 1)
    end
    visit notification_path(@notification)

    card = find("#comment-#{comment.id}")
    profile = window_opened_by { card.click_link 'reviewer' }
    within_window(profile) { assert_text 'Reviewer profile' }
    profile.close
    assert_text 'Ready for review'

    within card do
      find('button[aria-expanded="true"]').click
      assert_no_text 'Ready for review'
      find('button[aria-expanded="false"]').click
      assert_text 'Ready for review'
    end
  end

  test 'notification navigation preserves the draft sidebar filter' do
    Octobox.stubs(:include_comments?).returns(true)
    subject = create(:subject, notifications: [@notification], draft: true, comment_count: 60)
    create_list(:comment, 60, subject: subject)
    create(:subject, notifications: [@unread_notification], draft: true)
    visit '/?draft=true'

    within "#notification-#{@notification.id}" do
      click_link 'Fix the widget'
    end

    assert_current_path notification_path(@notification, draft: true)
    within '.flex-sidebar' do
      assert_selector 'a.nav-link.active', text: 'Draft'
    end
    within '.filter-options' do
      assert_link 'Draft'
    end
    neighbor = first('a.previous.btn-outline-dark, a.next.btn-outline-dark')
    assert_equal notification_path(@unread_notification, draft: true), URI.parse(neighbor[:href]).request_uri

    all("a[href*='/expand_comments']", minimum: 2).each do |link|
      assert_includes link[:href], 'draft=true'
    end

    find('#more-comments a').click
    assert_current_path expand_comments_notification_path(@notification, draft: true)
    assert_no_selector '#more-comments'

    first('a.previous.btn-outline-dark, a.next.btn-outline-dark').click
    assert_current_path notification_path(@unread_notification, draft: true)
  end

  test 'sidebar starred link navigates to starred view' do
    create(:notification, user: @user, starred: true, subject_title: 'Starred item')
    within '.flex-sidebar' do
      click_link 'Starred'
    end
    assert_current_path(/starred=true/)
    within '.flex-sidebar' do
      assert_selector 'a.nav-link.active', text: 'Starred'
    end
    assert_text 'Starred item'
  end
end
