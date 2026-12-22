# frozen_string_literal: true
require 'test_helper'

class HooksControllerTest < ActionController::TestCase
  test 'labels webhook payload' do
    repository = create(:repository, github_id: 139431141)
    notification = create(:notification, repository_full_name: repository.full_name)
    subject = create(:subject, repository: repository, url: notification.subject_url)
    label = create(:label, subject: subject, name: ':carrot:')
    Notification.any_instance.expects(:update_subject)
    send_webhook 'label'
  end

  test 'github_app_authorization webhook payload' do
    user = create(:user, app_token: 'abcdefg', github_id: 1060)
    send_webhook 'github_app_authorization'
    user.reload
    assert_nil user.app_token
  end

  test 'installation_repositories webhook payload' do
    stub_access_tokens_request
    app = create(:app_installation, github_id: 293804)
    send_webhook 'installation_repositories'
    assert_equal Repository.count, 1
  end

  test 'installation webhook payload' do
    stub_access_tokens_request
    send_webhook 'installation'
    assert_equal AppInstallation.count, 1
  end

  test 'installation new_permissions_accepted webhook payload' do
    stub_access_tokens_request
    app = create(:app_installation, github_id: 293804, permission_pull_requests: 'read')
    response = { status: 200, body: file_fixture('app_installation.json'), headers: { 'Content-Type' => 'application/json' } }
    stub_request(:get, "https://api.github.com/app/installations/293804").and_return(response)
    send_webhook 'installation', 'installation_update'
    app.reload
    assert_equal app.permission_pull_requests, "write"
  end

  test 'installation deleted webhook payload removes the installation' do
    app = create(:app_installation, github_id: 293804)
    create(:repository, app_installation: app)
    @request.headers['X-GitHub-Event'] = 'installation'

    post :create, body: { action: 'deleted', installation: { id: 293804 } }.to_json

    assert_response :success
    assert_equal 0, AppInstallation.count
    assert_equal 0, Repository.count
  end

  test 'marketplace_purchase webhook payload records the purchase' do
    plan = create(:subscription_plan, github_id: 9)
    payload = {
      action: 'purchased',
      marketplace_purchase: { account: { id: 1060 }, billing_cycle: 'monthly', unit_count: 1, on_free_trial: false, plan: { id: 9 } }
    }
    @request.headers['X-GitHub-Event'] = 'marketplace_purchase'

    Sidekiq.testing!(:inline) do
      inline_sidekiq_status { post :create, body: payload.to_json }
    end

    assert_response :success
    assert_equal plan, SubscriptionPurchase.find_by(account_id: 1060).subscription_plan
  end

  test 'marketplace_purchase webhook payload ignores pending changes' do
    create(:subscription_plan, github_id: 9)
    payload = { action: 'pending_change', marketplace_purchase: { account: { id: 1060 }, unit_count: 1, plan: { id: 9 } } }
    @request.headers['X-GitHub-Event'] = 'marketplace_purchase'

    Sidekiq.testing!(:inline) do
      inline_sidekiq_status { post :create, body: payload.to_json }
    end

    assert_response :success
    assert_equal 0, SubscriptionPurchase.count
  end

  test 'issues webhook payload' do
    send_webhook 'issues'
    assert_equal Subject.count, 1
  end

  test 'pull_request webhook payload' do
    send_webhook 'pull_request'
    assert_equal Subject.count, 1
  end

  test 'pull_request_review webhook payload' do
    send_webhook 'pull_request_review'
    assert_equal Subject.count, 1
  end

  test 'pull_request_review_comment webhook payload' do
    send_webhook 'pull_request_review_comment'
    assert_equal Subject.count, 1
  end

  test 'issue_comment webhook payload' do
    send_webhook 'issue_comment'
    assert_equal Subject.count, 1
  end

  test 'check events refresh the whole commit even when one job succeeds' do
    notification = create(:notification, user: create(:user))
    sha = 'a10867b14bb761a232cd80139fbd4c0d33264240'
    subject = create(:subject, sha: sha, url: notification.subject_url)
    payload = { repository: { full_name: subject.repository_full_name }, action: 'completed' }

    { 'check_run' => 'failure', 'check_suite' => 'success' }.each do |event, state|
      stub_checks(state)
      @request.headers['X-GitHub-Event'] = event
      Sidekiq.testing!(:inline) do
        inline_sidekiq_status do
          post :create, body: payload.merge(event => { head_sha: sha, conclusion: 'success' }).to_json
        end
      end
      assert_equal state, subject.reload.status
    end
  end

  test 'check events delay the status sync so a burst collapses into one job' do
    sha = 'a10867b14bb761a232cd80139fbd4c0d33264240'
    Octobox.stubs(:background_jobs_enabled?).returns(true)
    SyncStatusWorker.expects(:perform_in).with(SyncStatusWorker::DEBOUNCE, sha, 'octobox/octobox')

    @request.headers['X-GitHub-Event'] = 'check_run'
    post :create, body: { repository: { full_name: 'octobox/octobox' }, check_run: { head_sha: sha } }.to_json
    assert_response :success
  end

  test 'status webhook payload' do
    stub_notifications_request
    stub_repository_request
    user = create(:user)
    notification = create(:notification, user: user)
    subject = create(:subject, repository_full_name: 'Codertocat/Hello-World',
                               sha: 'a10867b14bb761a232cd80139fbd4c0d33264240',
                               url: notification.subject_url)

    stub_checks('failure')

    send_webhook 'status'
    subject.reload
    assert_equal subject.status, 'failure'
  end

  test 'repository webhook payload' do
    send_webhook 'repository'
    assert_equal Repository.count, 1
  end

  test 'issues webhook skips a user synced inside the default throttle window' do
    involve_recently_synced_user_in_issue
    SyncNotificationsWorker.expects(:perform_in).never

    set_env('WEBHOOK_SYNC_THROTTLE_SECONDS', nil) { send_webhook 'issues' }
  end

  test 'issues webhook schedules a sync for that user when WEBHOOK_SYNC_THROTTLE_SECONDS is 30' do
    recently_synced_user = involve_recently_synced_user_in_issue
    SyncNotificationsWorker.expects(:perform_in).with(1.minute, recently_synced_user.id)

    set_env('WEBHOOK_SYNC_THROTTLE_SECONDS', 30) { send_webhook 'issues' }
  end

  test 'accepts webhook with valid signature when secret is configured' do
    Octobox.config.stubs(:github_webhook_secret).returns('mysecret')
    body = File.read("#{Rails.root}/test/fixtures/github_webhooks/github_app_authorization.json")

    @request.headers['X-Hub-Signature'] = "sha1=#{OpenSSL::HMAC.hexdigest(OpenSSL::Digest.new('sha1'), 'mysecret', body)}"
    @request.headers['X-GitHub-Event'] = 'github_app_authorization'
    post :create, body: body

    assert_response :success
  end

  test 'rejects webhook with invalid signature when secret is configured' do
    Octobox.config.stubs(:github_webhook_secret).returns('mysecret')
    body = File.read("#{Rails.root}/test/fixtures/github_webhooks/github_app_authorization.json")

    @request.headers['X-Hub-Signature'] = "sha1=#{'0' * 40}"
    @request.headers['X-GitHub-Event'] = 'github_app_authorization'

    assert_raises ActiveSupport::MessageVerifier::InvalidSignature do
      post :create, body: body
    end
  end

  test 'rejects webhook with missing signature header when secret is configured' do
    Octobox.config.stubs(:github_webhook_secret).returns('mysecret')
    body = File.read("#{Rails.root}/test/fixtures/github_webhooks/github_app_authorization.json")

    @request.headers['X-GitHub-Event'] = 'github_app_authorization'

    assert_raises ActiveSupport::MessageVerifier::InvalidSignature do
      post :create, body: body
    end
  end
end

def send_webhook(event_type, fixture = nil)
  fixture = event_type if fixture.nil?
  @request.headers['X-GitHub-Event'] = event_type
  Sidekiq.testing!(:inline) do
    inline_sidekiq_status do
      post :create, body: File.read("#{Rails.root}/test/fixtures/github_webhooks/#{fixture}.json")
    end
  end
  assert_response :success
end

def involve_recently_synced_user_in_issue
  Octobox.config.stubs(:github_app).returns(true)
  user = create(:user, last_synced_at: 1.minute.ago)
  create(:notification, user: user, repository_full_name: 'andrew/no-rabbits',
                        subject_url: 'https://api.github.com/repos/andrew/no-rabbits/issues/5')
  user
end
