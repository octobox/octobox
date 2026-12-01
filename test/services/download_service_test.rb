# frozen_string_literal: true
require 'test_helper'

class DownloadServiceTest < ActiveSupport::TestCase
  include NotificationTestHelper

  test '#download fetches all read notification for a new user' do
    stub_fetch_subject_enabled(value: false)
    user = create(:user, last_synced_at: nil)
    all_notifications = notifications_from_fixture('newuser_all_notifications.json')
    expected_attributes = build_expected_attributes(all_notifications)
    download_service = DownloadService.new(user)
    stub_notifications_request(
      url: 'https://api.github.com/notifications?all=true&per_page=100',
      body: file_fixture('newuser_all_notifications.json')
    )
    stub_notifications_request(
      url: 'https://api.github.com/notifications?per_page=100',
      body: file_fixture('newuser_notifications.json')
    )
    download_service.download
    notifications = user.notifications.map(&:attributes)
    expected_attributes.each do |expected|
      assert attrs = notifications.select{|n| n['github_id'] == expected['github_id']}.first
      assert_equal attrs, attrs.merge(expected)
    end
  end

  test '#download fetches notifications newer than the oldest unread' do
    stub_fetch_subject_enabled(value: false)
    user = create(:morty)
    create(:notification, last_read_at: 5.days.ago, updated_at: 30.minutes.ago, user: user)
    download_service = DownloadService.new(user)
    stub_notifications_request(
      url: "https://api.github.com/notifications?all=true&per_page=100"
    )
    stub_notifications_request(
      url: 'https://api.github.com/notifications?per_page=100'
    )
    assert_nothing_raised { download_service.download }
  end

  test '#download will create new notification' do
    stub_fetch_subject_enabled(value: false)
    expected_attributes = build_expected_attributes(notifications_from_fixture('morty_notifications.json'))
    stub_notifications_request(body: file_fixture('morty_notifications.json'))
    user = create(:morty)
    user.notifications.destroy_all
    user.download_service.download
    notifications = user.notifications.map(&:attributes)
    expected_attributes.each do |expected|
      assert attrs = notifications.select{|n| n['github_id'] == expected['github_id']}.first
      assert_equal attrs, attrs.merge(expected)
    end
  end

  test '#download does not recreate a notification the user deleted' do
    stub_fetch_subject_enabled(value: false)
    stub_notifications_request(body: file_fixture('morty_notifications.json'))
    user = create(:morty)
    user.download_service.download
    deleted = user.notifications.find_by!(github_id: 2147650093)
    count = user.notifications.count
    deleted.delete

    user.reload.download_service.download

    assert_nil user.notifications.find_by(github_id: deleted.github_id)
    assert_equal count - 1, user.notifications.count
  end

  test '#download recreates a deleted notification that has new activity' do
    stub_fetch_subject_enabled(value: false)
    stub_notifications_request(body: file_fixture('morty_notifications.json'))
    user = create(:morty)
    user.download_service.download
    deleted = user.notifications.find_by!(github_id: 2147650093)
    deleted.delete
    user.update_column(:last_synced_at, deleted.updated_at - 1.minute)

    user.reload.download_service.download

    assert user.notifications.find_by(github_id: deleted.github_id)
  end

  test "#download will update and unarchive a notification" do
    stub_fetch_subject_enabled(value: false)
    expected_attributes =  build_expected_attributes(notifications_from_fixture('morty_notifications.json'))
                             .find{|n| n['github_id'] == 2147650093}
    stub_notifications_request(body: file_fixture('morty_notifications.json'))
    user = create(:morty)
    notification = user.notifications.find_by_github_id(2147650093)
    assert notification.archived?
    refute notification.unread?
    user.download_service.download
    notification.reload
    assert notification.unread?
    refute notification.archived?
    attrs = notification.attributes
    assert_equal attrs, attrs.merge(expected_attributes)
  end

  # GitHub bumps a thread's updated_at for the user's own activity (e.g. their
  # own comment) without advancing the list's Last-Modified, so the
  # If-Modified-Since request answers 304 and only the unfiltered fetch sees it.
  test "#download updates a notification only present in the unfiltered fetch" do
    stub_fetch_subject_enabled(value: false)
    expected_attributes = build_expected_attributes(notifications_from_fixture('morty_notifications.json'))
                            .find{|n| n['github_id'] == 2147650093}
    stub_notifications_request(body: file_fixture('morty_notifications.json'))
    stub_request(:get, %r{\Ahttps://api\.github\.com/notifications})
      .with(headers: { 'If-Modified-Since' => /.+/ })
      .to_return(status: 304, body: '')
    user = create(:morty)
    notification = user.notifications.find_by_github_id(2147650093)
    user.download_service.download
    notification.reload
    refute notification.archived?
    attrs = notification.attributes
    assert_equal attrs, attrs.merge(expected_attributes)
  end

  test "#download will set the url for a Repository invitation correctly" do
    stub_fetch_subject_enabled(value: false)
    stub_notifications_request(body: file_fixture('repository_invitation_notification.json'))
    user = create(:user, last_synced_at: nil)

    user.download_service.download

    assert notification = Notification.last
    assert_equal 'RepositoryInvitation', notification.subject_type
    assert_match %r{https://github.com/.+/invitations$}, notification.subject_url
  end

  test '#download handles no new notifications' do
    user = create(:morty)
    download_service = DownloadService.new(user)
    stub_notifications_request(
      url: "https://api.github.com/notifications?all=true&per_page=100",
      body: ''
    )
    stub_notifications_request(
      url: 'https://api.github.com/notifications?per_page=100',
      body: ''
    )
    assert_nothing_raised { download_service.download }
  end

  test '#download advances last_synced_at when every notification is stored' do
    stub_fetch_subject_enabled(value: false)
    user = create(:user, last_synced_at: nil)
    stub_notifications_request(
      url: 'https://api.github.com/notifications?all=true&per_page=100',
      body: file_fixture('newuser_all_notifications.json')
    )
    stub_notifications_request(
      url: 'https://api.github.com/notifications?per_page=100',
      body: file_fixture('newuser_notifications.json')
    )

    DownloadService.new(user).download

    assert_not_nil user.reload.last_synced_at
  end

  test '#download leaves last_synced_at alone when a notification is dropped' do
    stub_fetch_subject_enabled(value: false)
    previous = Time.utc(2016, 12, 19, 12)
    user = create(:user, last_synced_at: previous)
    stub_notifications_request(
      url: 'https://api.github.com/notifications?all=true&per_page=100',
      body: file_fixture('newuser_all_notifications.json')
    )
    stub_notifications_request(
      url: 'https://api.github.com/notifications?per_page=100',
      body: file_fixture('newuser_notifications.json')
    )
    Notification.any_instance.stubs(:update_from_api_response)
                .raises(ActiveRecord::RecordNotUnique.new('duplicate'))

    DownloadService.new(user).download

    assert_equal previous, user.reload.last_synced_at,
                 'a dropped notification must not be skipped by the next sync'
  end

  test '#download stores the subject on retry after the repository update fails' do
    stub_background_jobs_enabled(value: false)
    stub_fetch_subject_enabled
    stub_comments_requests
    api_notification = Oj.load(file_fixture('morty_notifications.json').read).first
    stub_notifications_request(body: Oj.dump([api_notification], mode: :compat))
    user = create(:user)
    Repository.stubs(:find_or_create_by).raises(ActiveRecord::RecordNotUnique.new('duplicate'))

    DownloadService.new(user).download
    Repository.unstub(:find_or_create_by)
    DownloadService.new(user).download

    notification = user.notifications.find_by!(github_id: api_notification['id'])
    assert_equal 'closed', notification.subject&.state
  end
end
