# frozen_string_literal: true
require 'test_helper'

class SubjectTest < ActiveSupport::TestCase

  setup do
    stub_include_comments
  end

  test 'update_labels creates a label when a matching one does not exist' do
    subject = create(:subject)
    labels = [load_fixture("label.json")["label"]]
    assert 0, subject.labels.count

    subject.update_labels labels

    label = subject.labels.first
    assert_equal true, label.present?
    assert_equal 2147484814, label.github_id
    assert_equal "080bcc", label.color
    assert_equal ":carrot: :carrot:", label.name
    assert_equal 1, subject.labels.count
  end

  test 'update_labels updates labels' do
    subject = create(:subject)
    create(:label, subject: subject, github_id: "2147484814")
    labels = [load_fixture("label.json")["label"]]
    assert_equal 1, subject.labels.count

    subject.update_labels labels

    label = subject.labels.first.reload
    assert_equal true, label.present?
    assert_equal 2147484814, label.github_id
    assert_equal "080bcc", label.color
    assert_equal ":carrot: :carrot:", label.name
    assert_equal 1, subject.labels.count
  end

  test 'update_labels destroys labels that no longer exist' do
    subject = create(:subject)
    label = create(:label, subject: subject)
    labels = [load_fixture("label.json")["label"]]

    assert true, label.persisted?

    subject.update_labels labels

    assert true, label.destroyed?
  end

  test 'sync_status updates a rerun and clears the badge when there is no CI' do
    sha = 'a10867b14bb761a232cd80139fbd4c0d33264240'
    notification = create(:notification, user: create(:user))
    subject = create(:subject, url: notification.subject_url, status: 'failure', sha: sha)

    stub_checks('pending')
    Subject.sync_status(sha, 'octobox/octobox')
    assert_equal 'pending', subject.reload.status

    stub_checks(nil)
    Subject.sync_status(sha, 'octobox/octobox')
    assert_nil subject.reload.status
  end

  test 'sync_status updates every subject that shares the commit' do
    sha = 'a10867b14bb761a232cd80139fbd4c0d33264240'
    subjects = [901, 902].map do |number|
      url = "https://api.github.com/repos/octobox/octobox/pulls/#{number}"
      create(:notification, user: create(:user), subject_url: url)
      create(:subject, url: url, sha: sha)
    end

    stub_checks('success')
    Subject.sync_status(sha, 'octobox/octobox')

    assert_equal %w[success success], subjects.map { |subject| subject.reload.status }
  end

  test 'sync_status falls back to commit statuses without the Checks permission' do
    stub_request(:get, %r{/commits/\w+/check-runs})
      .to_return(status: 403, body: { message: 'Resource not accessible by integration' }.to_json,
                 headers: { 'Content-Type' => 'application/json' })
    sha = 'a10867b14bb761a232cd80139fbd4c0d33264240'
    user = create(:user)
    notification = create(:notification, user: user)
    subject = create(:subject, url: notification.subject_url, status: "pending", sha: sha)

    url = "https://api.github.com/repos/octobox/octobox/commits/#{sha}/status"
    response = { status: 200, body: file_fixture('status_success.json'), headers: { 'Content-Type' => 'application/json' } }
    stub_request(:get, url).and_return(response)

    Subject.sync_status(sha, 'octobox/octobox')

    subject.reload

    assert_equal 'success', subject.status
  end

  test 'sync_status keeps the status when check runs are rate limited' do
    json = { 'Content-Type' => 'application/json' }
    stub_request(:get, %r{/commits/\w+/check-runs})
      .to_return(status: 403, body: { message: 'API rate limit exceeded' }.to_json, headers: json)
    stub_request(:get, %r{/commits/\w+/status})
      .to_return(status: 200, body: file_fixture('status_success.json'), headers: json)
    sha = 'a10867b14bb761a232cd80139fbd4c0d33264240'
    notification = create(:notification, user: create(:user))
    subject = create(:subject, url: notification.subject_url, status: 'failure', sha: sha)

    Subject.sync_status(sha, 'octobox/octobox')

    assert_equal 'failure', subject.reload.status
  end

  test 'sync updates comment_count of an issue' do
    remote_subject = load_fixture('subject_56.json')
    subject = create(:subject)
    subject.sync(remote_subject)
    assert_equal 8, subject.comment_count
  end

  test 'sync updates comment_count of a pull request' do
    stub_comments_requests

    remote_subject = load_fixture('merged_pull_request.json')

    user = create(:user)
    create(:notification, subject_url:remote_subject['url'], user: user)
    subject = create(:subject, url: remote_subject['url'])
    subject.sync(remote_subject)
    assert_equal 0, subject.comment_count
  end

  test 'sync updates comment_count of a commit' do
    remote_subject = load_fixture('commit_no_author.json')
    subject = create(:subject)
    subject.sync(remote_subject)
    assert_equal 2, subject.comment_count
  end

  test 'sync updates body of an issue' do
    remote_subject = load_fixture('subject_56.json')
    subject = create(:subject)
    subject.sync(remote_subject)
    assert subject.body.present?
  end

  test "sync doesn't update comment_count of releases" do
    remote_subject = load_fixture('release.json')
    subject = create(:subject, comment_count: nil)
    subject.sync(remote_subject)
    assert_nil subject.comment_count
  end

  test 'sync updates a matching subject' do
    remote_subject = load_fixture('subject_56.json')
    subject = create(:subject, url: remote_subject['url'], comment_count: nil)
    subject.sync(remote_subject)
    assert_equal 8, subject.comment_count
  end

  test 'sync removes duplicated labels' do
    remote_subject = load_fixture('subject_56.json')
    subject = create(:subject, url: remote_subject['url'])
    2.times { create(:label, subject: subject, github_id: 2, name: 'question') }

    Subject.sync(remote_subject)

    assert_equal ['question'], subject.labels.reload.map(&:name)
  end

  test 'sync removes labels when the remote subject has none left' do
    remote_subject = load_fixture('subject_56.json')
    remote_subject['labels'] = []
    subject = create(:subject, url: remote_subject['url'])
    create(:label, subject: subject, github_id: 2, name: 'question')

    Subject.sync(remote_subject)

    assert_empty subject.labels.reload
  end

  test 'sync keeps labels when the remote subject has no labels key' do
    remote_subject = load_fixture('subject_56.json')
    remote_subject.delete('labels')
    subject = create(:subject, url: remote_subject['url'])
    create(:label, subject: subject, github_id: 2, name: 'question')

    Subject.sync(remote_subject)

    assert_equal ['question'], subject.labels.reload.map(&:name)
  end

  test 'sync locks the subject while updating labels' do
    remote_subject = load_fixture('subject_56.json')
    subject = create(:subject, url: remote_subject['url'])

    queries = []
    callback = ->(*, payload) { queries << payload[:sql] }
    ActiveSupport::Notifications.subscribed(callback, 'sql.active_record') do
      Subject.sync(remote_subject)
    end

    lock = queries.index { |sql| sql.include?('FOR UPDATE') }
    insert = queries.index { |sql| sql.start_with?('INSERT INTO "labels"') }
    assert lock, 'expected a row lock on the subject'
    assert insert, 'expected a label to be inserted'
    assert lock < insert
  end

  test 'sync removes duplicated subjects and keeps the oldest' do
    remote_subject = load_fixture('subject_56.json')
    subject = create(:subject, url: remote_subject['url'], comment_count: nil)
    duplicate = subject.dup
    duplicate.save!(validate: false)
    create(:label, subject: duplicate)

    Subject.sync(remote_subject)

    assert_equal [subject.id], Subject.where(url: remote_subject['url']).pluck(:id)
    assert_equal 8, subject.reload.comment_count
    assert_equal 0, Label.where(subject_id: duplicate.id).count
  end

  test 'sync keeps a duplicated subject that has a comment waiting to be posted' do
    remote_subject = load_fixture('subject_56.json')
    subject = create(:subject, url: remote_subject['url'])
    duplicate = subject.dup
    duplicate.save!(validate: false)
    comment = create(:comment, subject: duplicate, github_id: nil)

    Subject.sync(remote_subject)

    assert Subject.exists?(duplicate.id)
    assert Comment.exists?(comment.id)

    comment.update!(github_id: 123)
    Subject.sync(remote_subject)

    assert_equal [subject.id], Subject.where(url: remote_subject['url']).pluck(:id)
  end

  test 'sync removes a duplicated subject whose unposted comment is over a month old' do
    remote_subject = load_fixture('subject_56.json')
    subject = create(:subject, url: remote_subject['url'])
    duplicate = subject.dup
    duplicate.save!(validate: false)
    create(:comment, subject: duplicate, github_id: nil, created_at: 2.months.ago)

    Subject.sync(remote_subject)

    assert_equal [subject.id], Subject.where(url: remote_subject['url']).pluck(:id)
  end

  test 'sync moves comments from a duplicated subject to the one it keeps' do
    remote_subject = load_fixture('subject_56.json')
    subject = create(:subject, url: remote_subject['url'])
    duplicate = subject.dup
    duplicate.save!(validate: false)
    create(:comment, subject: subject, github_id: 1, body: 'on both')
    create(:comment, subject: subject, github_id: nil, body: 'not posted yet')
    create(:comment, subject: duplicate, github_id: 1, body: 'on both')
    create(:comment, subject: duplicate, github_id: 2, body: 'only on the duplicate')

    Subject.sync(remote_subject)

    assert_equal [subject.id], Subject.where(url: remote_subject['url']).pluck(:id)
    assert_equal [1, 2], subject.comments.where.not(github_id: nil).order(:github_id).pluck(:github_id)
    assert_equal 0, Comment.where(subject_id: duplicate.id).count
  end

  test 'sync locks on the url before creating a subject' do
    remote_subject = load_fixture('subject_56.json')

    queries = []
    callback = ->(*, payload) { queries << payload[:sql] }
    ActiveSupport::Notifications.subscribed(callback, 'sql.active_record') do
      Subject.sync(remote_subject)
    end

    lock = queries.index { |sql| sql.include?('pg_advisory_xact_lock') }
    insert = queries.index { |sql| sql.start_with?('INSERT INTO "subjects"') }
    assert lock, 'expected an advisory lock on the url'
    assert insert, 'expected a subject to be inserted'
    assert lock < insert
  end

  test "sync creates a new subject when a matching one can't be found" do
    assert_equal 0, Subject.count
    remote_subject = load_fixture('subject_56.json')
    Subject.sync(remote_subject)
    assert_equal 1, Subject.count
  end

  test 'sync sets the full name when there is repository info' do
    remote_subject = load_fixture('subject_56.json')
    remote_subject['repository'] = {'full_name' => 'repository full name'}
    subject = create(:subject)
    subject.sync(remote_subject)
    assert_equal 'repository full name', Subject.last.repository_full_name
  end

  test 'sync sets the full name when there is no repository info' do
    remote_subject = load_fixture('subject_56.json')
    assert_nil remote_subject['repository']
    remote_subject['repository'] = {'full_name' => 'repository full name'}
    subject = create(:subject)
    subject.sync(remote_subject)
    assert_equal 'repository full name', subject.repository_full_name
  end

  test 'sync sets the github_id' do
    remote_subject = load_fixture('subject_56.json')
    expected_github_id = 5
    remote_subject['id'] = expected_github_id
    subject = create(:subject)
    subject.sync(remote_subject)
    assert_equal expected_github_id, subject.github_id
  end

  test 'sync sets the state when the subject is merged' do
    stub_comments_requests

    remote_subject = load_fixture('merged_pull_request.json')

    user = create(:user)
    create(:notification, subject_url:remote_subject['url'], user: user)
    subject = create(:subject, url: remote_subject['url'])

    refute_empty remote_subject['merged_at']
    subject.sync(remote_subject)
    assert_equal 'merged', subject.state
  end

  test 'locking a subject pushes its notifications' do
    subject = create(:subject, locked: false)
    notification = create(:notification, subject_url: subject.url)

    ActionCable.server.expects(:broadcast).with("notifications:#{notification.user_id}", has_entry(id: notification.id)).once
    subject.update(locked: true)
  end

  test 'sync sets the state' do
    remote_subject = load_fixture('subject_56.json')
    assert_nil remote_subject['merged_at']
    subject = create(:subject)
    subject.sync(remote_subject)
    assert_equal 'closed', subject.state
  end

  test 'sync sets the author' do
    remote_subject = load_fixture('subject_56.json')
    subject = create(:subject)
    subject.sync(remote_subject)
    assert_equal 'andrew', subject.author
  end

  test "sync sets the author to nil when it's not present" do
    remote_subject = load_fixture('commit_no_author.json')
    subject = create(:subject)
    subject.sync(remote_subject)
    assert_nil subject.author
  end

  test 'sync sets the author of a release from author' do
    remote_subject = load_fixture('release.json')
    assert_nil remote_subject['user']
    subject = create(:subject)
    subject.sync(remote_subject)
    assert_equal 'jules2689', subject.author
  end

  test 'sync sets the author of a commit from author' do
    remote_subject = load_fixture('commit_no_author.json')
    remote_subject['author'] = { 'login' => 'andrew' }
    subject = create(:subject)
    subject.sync(remote_subject)
    assert_equal 'andrew', subject.author
  end

  test 'sync falls back to author when user is null' do
    remote_subject = load_fixture('release.json')
    remote_subject['user'] = nil
    subject = create(:subject)
    subject.sync(remote_subject)
    assert_equal 'jules2689', subject.author
  end

  test 'sync prefers user over author when both are present' do
    remote_subject = load_fixture('subject_56.json')
    remote_subject['author'] = { 'login' => 'someone-else' }
    subject = create(:subject)
    subject.sync(remote_subject)
    assert_equal 'andrew', subject.author
  end

  test 'sync sets a bot release author and links to the app' do
    remote_subject = load_fixture('release.json')
    remote_subject['author'] = { 'login' => 'github-actions[bot]' }
    subject = create(:subject)
    subject.sync(remote_subject)
    assert_equal 'github-actions[bot]', subject.author
    assert_equal '/apps/github-actions', subject.author_url_path
  end

  test 'sync sets the html_url' do
    remote_subject = load_fixture('subject_56.json')
    subject = create(:subject)
    subject.sync(remote_subject)
    assert_equal 'https://github.com/octobox/octobox/issues/56', subject.html_url
  end

  test 'sync sets the created_at value' do
    remote_subject = load_fixture('subject_56.json')
    subject = create(:subject)
    subject.sync(remote_subject)
    assert_equal DateTime.parse('2016-12-19T21:30:41Z'), subject.created_at
  end

  test "sync sets a default created_at value when it's not present" do
    created_at = DateTime.parse('2019-01-01 09:00:00')
    travel_to created_at
    remote_subject = load_fixture('commit_no_author.json')
    assert_nil remote_subject['created_at']
    subject = create(:subject)
    subject.sync(remote_subject)
    assert_equal created_at, subject.created_at
  end

  test 'sync sets the updated_at value' do
    remote_subject = load_fixture('subject_56.json')
    subject = create(:subject)
    subject.sync(remote_subject)
    assert_equal DateTime.parse('2016-12-27T20:10:18Z'), subject.updated_at
  end

  test "sync sets a default updated_at value when it's not present" do
    updated_at = DateTime.parse('2019-01-01 09:00:00')
    travel_to updated_at
    remote_subject = load_fixture('commit_no_author.json')
    assert_nil remote_subject['updated_at']
    subject = create(:subject)
    subject.sync(remote_subject)
    assert_equal updated_at, subject.updated_at
  end

  test 'sync sets the comment_count' do
    remote_subject = load_fixture('subject_56.json')
    refute_nil(remote_subject['comments'])
    subject = create(:subject)
    subject.sync(remote_subject)
    assert_equal 8, subject.comment_count
  end

  test 'sync sets the comment_count for commits' do
    remote_subject = load_fixture('commit_no_author.json')
    assert_nil(remote_subject['comments'])
    subject = create(:subject)
    subject.sync(remote_subject)
    assert_equal 2, subject.comment_count
  end

  test 'sync sets the assignees' do
    remote_subject = load_fixture('subject_57.json')
    subject = create(:subject)
    subject.sync(remote_subject)
    assert_equal ':andrew:', subject.assignees
  end

  test 'sync sets an empty assignees value when there are non present' do
    remote_subject = load_fixture('subject_56.json')
    subject = create(:subject)
    subject.sync(remote_subject)
    assert_equal '::', subject.assignees
  end

  test 'sync sets the locked value' do
    remote_subject = load_fixture('subject_56.json')
    subject = create(:subject)
    subject.sync(remote_subject)
    assert_equal false, subject.locked
  end

  test 'sync sets the sha' do
    stub_comments_requests

    remote_subject = load_fixture('merged_pull_request.json')

    user = create(:user)
    create(:notification, subject_url: remote_subject['url'], user: user)
    create(:subject, url: remote_subject['url'])

    subject = create(:subject)
    subject.sync(remote_subject)
    assert_equal '84b4e75e5f627d34f7a85982bda7b260f34db4dd', subject.sha
  end

  test "sync sets the sha to nil when it's not present" do
    remote_subject = load_fixture('subject_56.json')
    subject = create(:subject)
    subject.sync(remote_subject)
    assert_nil subject.sha
  end

  test 'sync sets the body' do
    stub_comments_requests

    remote_subject = load_fixture('merged_pull_request.json')
    remote_subject['body'] << "\u0000" # create null terminated string

    user = create(:user)
    create(:notification, subject_url:remote_subject['url'], user: user)
    create(:subject, url: remote_subject['url'])

    subject = create(:subject)
    subject.sync(remote_subject)
    assert_equal 'Fixed this thing', subject.body
  end

  test 'sync updates labels when the subjects is persisted and labels are present in the remote subject' do
    remote_subject = load_fixture('subject_56.json')
    subject = create(:subject)
    subject.expects(:update_labels)
    subject.sync(remote_subject)
  end

  test 'sync does not update labels when the subject is not persisted' do
    remote_subject = load_fixture('subject_56.json')
    subject = build(:subject)
    subject.expects(:valid?).at_least_once.returns(false)
    subject.expects(:update_labels).never
    subject.sync(remote_subject)
    assert_equal 0, Subject.count
  end

  test 'sync updates the comments when the subject is persisted and comments are available' do
    remote_subject = load_fixture('subject_56.json')
    subject = build(:subject)
    Octobox.expects(:include_comments?).returns(true)
    subject.expects(:update_comments)
    subject.sync(remote_subject)
    assert subject.persisted?
  end

  test 'notification sync downloads comments when the user only has a personal access token' do
    stub_personal_access_tokens_enabled
    remote_subject = load_fixture('subject_56.json')
    stub_request(:get, remote_subject['url'])
      .to_return(status: 200, body: file_fixture('subject_56.json'), headers: { 'Content-Type' => 'application/json' })
    stub_request(:get, remote_subject['url'] + '/comments?since')
      .to_return(status: 200, body: file_fixture('subject_58_comments.json'), headers: { 'Content-Type' => 'application/json' })

    user = build(:user, access_token: nil, personal_access_token: 'FAKE_PERSONAL_ACCESS_TOKEN')
    stub_user_request(user: user)
    user.save!
    notification = create(:notification, subject_url: remote_subject['url'], user: user)

    notification.update_subject_in_foreground(true)

    assert_equal 13, notification.subject.comments.count
  end

  test 'sync updates reviews and review comemnts when the subject is a pull request' do
    remote_subject = load_fixture('subject_58.json')
    stub_review_requests

    user = create(:user)
    create(:notification, subject_url:remote_subject['url'], user: user)
    subject = create(:subject, url: remote_subject['url'])

    subject.sync(remote_subject)

    assert_equal 24, subject.comments.count
  end

  test 'review states are saved is there is a review with a state' do
    remote_subject = load_fixture('subject_58.json')
    stub_review_requests

    user = create(:user)
    create(:notification, subject_url:remote_subject['url'], user: user)
    create(:subject, url: remote_subject['url'])

    Subject.sync_comments(remote_subject)

    assert_equal 1, Comment.where(review_state: "CHANGES_REQUESTED").count

  end

  test 'sync replaces every comment-only review with its comments' do
    stub_include_comments
    remote_subject = load_fixture('subject_58.json')
    url = remote_subject['url']
    json = { 'Content-Type' => 'application/json' }
    reviews = [501, 502].map do |id|
      { id: id, state: 'COMMENTED', pull_request_url: url, body: '', user: { login: 'reviewer' }, submitted_at: '2026-01-02T03:04:05Z' }
    end
    reviews << { id: 503, state: 'APPROVED', body: 'ship it', user: { login: 'reviewer' }, submitted_at: '2026-01-02T03:04:05Z' }
    stub_request(:get, "#{url.gsub('/pulls/', '/issues/')}/comments?since").to_return(status: 200, body: '[]', headers: json)
    stub_request(:get, "#{url}/comments?since").to_return(status: 200, body: '[]', headers: json)
    stub_request(:get, "#{url}/reviews?since").to_return(status: 200, body: reviews.to_json, headers: json)
    [501, 502].each do |id|
      comment = { id: id + 100, body: 'inline note', url: "#{url}/comments/#{id + 100}", user: { login: 'reviewer' }, created_at: '2026-01-02T03:04:05Z' }
      stub_request(:get, "#{url}/reviews/#{id}/comments?since").to_return(status: 200, body: [comment].to_json, headers: json)
    end
    stub_checks('success')
    create(:notification, subject_url: url, user: create(:user))
    subject = create(:subject, url: url)

    subject.sync(remote_subject)

    assert_equal [503, 601, 602], subject.comments.pluck(:github_id).sort
  end

  test 'sync does not update comments when subject is not persisted' do
    remote_subject = load_fixture('subject_56.json')
    subject = build(:subject)
    subject.expects(:valid?).at_least_once.returns(false)
    subject.expects(:update_comments).never
    subject.sync(remote_subject)
    assert_equal 0, Subject.count
  end

  test 'sync does not update comments when comments are disabled' do
    remote_subject = load_fixture('subject_56.json')
    Octobox.expects(:include_comments?).at_least_once.returns(false)
    subject = create(:subject)
    subject.expects(:update_comments).never
    subject.sync(remote_subject)
  end

  test 'sync does not update comments when the subejct has no comments' do
    remote_subject = load_fixture('release.json')
    subject = create(:subject)
    Octobox.expects(:include_comments?).at_least_once.returns(true)
    subject.expects(:update_comments).never
    subject.sync(remote_subject)
  end

  test 'sync updates the status when the subject is persisted' do
    remote_subject = load_fixture('subject_56.json')
    subject = create(:subject)
    subject.expects(:update_status)
    subject.sync(remote_subject)
  end

  test 'sync does not update the status when the subject is not persisted' do
    remote_subject = load_fixture('subject_56.json')
    subject = build(:subject)
    subject.expects(:valid?).at_least_once.returns(false)
    subject.expects(:update_status).never
    subject.sync(remote_subject)
    refute subject.persisted?
  end

  test 'sync updates involved users when the subject is persisted and there are notifiable fields that have changed' do
    remote_subject = load_fixture('subject_56.json')
    subject = create(:subject)
    subject.expects(:sync_involved_users)
    subject.sync(remote_subject)
  end

  test 'sync does not update involved users when the subject is not persisted' do
    remote_subject = load_fixture('subject_56.json')
    subject = build(:subject)
    subject.expects(:valid?).at_least_once.returns(false)
    subject.expects(:sync_involved_users).never
    subject.sync(remote_subject)
    assert_equal 0, Subject.count
  end

  test 'sync does not update involved users when there are no saved changes' do
    remote_subject = load_fixture('subject_56.json')
    subject = create(:subject)
    subject.sync(remote_subject)
    subject.expects(:sync_involved_users).never
    subject.sync(remote_subject)
  end

  test 'sync does not update involved users when there are no notifiable fields' do
    remote_subject = load_fixture('subject_56.json')
    subject = create(:subject)
    subject.expects(:notifiable_fields).returns([])
    subject.expects(:sync_involved_users).never
    subject.sync(remote_subject)
  end

  test 'sync carries on when GitHub refuses the comments, reviews and status' do
    stub_include_comments
    remote_subject = load_fixture('subject_58.json')
    comments = stub_request(:get, %r{/issues/1141/comments}).to_return(status: 404)
    review_comments = stub_request(:get, %r{/pulls/1141/comments}).to_return(status: 404)
    reviews = stub_request(:get, %r{/pulls/1141/reviews}).to_return(status: 404)
    status = stub_request(:get, %r{/commits/\w+/status}).to_return(status: 404)
    create(:notification, subject_url: remote_subject['url'], user: create(:user))
    subject = create(:subject, url: remote_subject['url'], state: 'closed')

    subject.sync(remote_subject)

    assert_equal 'open', subject.reload.state
    assert_equal 0, subject.comments.count
    assert_nil subject.status
    [comments, review_comments, reviews, status].each { |request| assert_requested request }
  end

  test 'sync replaces a review that only has comments with those comments' do
    stub_include_comments
    remote_subject = load_fixture('subject_58.json')
    url = remote_subject['url']
    json = { 'Content-Type' => 'application/json' }
    review = { id: 501, state: 'COMMENTED', pull_request_url: url, body: '', user: { login: 'reviewer' }, submitted_at: '2026-01-02T03:04:05Z' }
    review_comment = { id: 601, body: 'inline note', url: "#{url}/comments/601", user: { login: 'reviewer' },
                       author_association: 'MEMBER', created_at: '2026-01-02T03:04:05Z' }
    stub_request(:get, "#{url.gsub('/pulls/', '/issues/')}/comments?since").to_return(status: 200, body: '[]', headers: json)
    stub_request(:get, "#{url}/comments?since").to_return(status: 200, body: '[]', headers: json)
    stub_request(:get, "#{url}/reviews?since").to_return(status: 200, body: [review].to_json, headers: json)
    stub_request(:get, "#{url}/reviews/501/comments?since").to_return(status: 200, body: [review_comment].to_json, headers: json)
    stub_checks('success')
    create(:notification, subject_url: url, user: create(:user))
    subject = create(:subject, url: url)

    subject.sync(remote_subject)

    assert_equal [601], subject.comments.pluck(:github_id)
    assert_equal 'inline note', subject.comments.first.body
  end

  test 'sync leaves the status empty while a pending status has no checks' do
    remote_subject = load_fixture('subject_58.json')
    stub_request(:get, %r{/(issues|pulls)/1141/(comments|reviews)}).to_return(status: 404)
    stub_checks(nil)
    create(:notification, subject_url: remote_subject['url'], user: create(:user))
    subject = create(:subject, url: remote_subject['url'])

    subject.sync(remote_subject)

    assert_nil subject.reload.status
  end

  test 'sync uses the app installation token for a repository with the app installed' do
    stub_access_tokens_request
    remote_subject = load_fixture('subject_58.json')
    app_installation = create(:app_installation)
    create(:repository, full_name: 'octobox/octobox', app_installation: app_installation)
    stub_request(:get, %r{/(issues|pulls)/1141/(comments|reviews)}).to_return(status: 404)
    stub_checks(nil)
    status = stub_request(:get, %r{/commits/\w+/status})
      .with(headers: { 'Authorization' => 'token v1.1f699f1069f60xxx' })
      .to_return(status: 200, body: file_fixture('subject_58_status.json'), headers: { 'Content-Type' => 'application/json' })
    subject = create(:subject, url: remote_subject['url'], repository_full_name: 'octobox/octobox')

    subject.sync(remote_subject)

    assert_requested status
    assert_equal 'success', subject.reload.status
  end

  test 'sync takes the repository name from full_name when the payload has no repository' do
    remote_subject = load_fixture('subject_56.json').merge('full_name' => 'andrew/renamed')
    subject = create(:subject, url: remote_subject['url'])

    subject.sync(remote_subject)

    assert_equal 'andrew/renamed', subject.reload.repository_full_name
  end

  def load_fixture(filename)
    Oj.load(file_fixture(filename).read)
  end
end
