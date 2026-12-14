require 'test_helper'

class ApiContractTest < ActionDispatch::IntegrationTest
  SPEC = YAML.safe_load_file(Rails.root.join('openapi.yaml'))

  OPERATIONS = SPEC.fetch('paths').each_with_object({}) do |(path, methods), operations|
    methods.except('parameters').each do |verb, action|
      operations[action.fetch('operationId')] = [path, verb, action]
    end
  end

  setup do
    stub_fetch_subject_enabled
    stub_include_comments
    stub_background_jobs_enabled
    @user = create(:user)
    @headers = { 'Authorization' => "Bearer #{@user.api_token}" }
    @subject = create(:subject)
    @notification = create(:notification, user: @user, subject: @subject)
  end

  test 'notification, profile and saved search responses follow the published schemas' do
    assert_equal @user.id, request_api('ReturnUserProfile').dig('user', 'id')
    assert_equal @notification.id, request_api('GetNotification', id: @notification.id)['id']
    assert @notification.reload.unread?
    search = request_api('CreatePinnedSearch', params: { pinned_search: { name: 'Mine', query: 'inbox:true' } })
    assert_includes request_api('ReturnPinnedSearches')['pinned_searches'], search
    request_api('UpdateUser', id: @user.id, params: { user: { refresh_interval: 60_000 } })
    assert_equal 60_000, @user.reload.refresh_interval
  end

  test 'documented bulk requests change only the selected records' do
    other = create(:notification, user: @user)
    extra = create(:notification, user: @user)
    request_api('MarkRead', query: "id[]=#{other.id}&id[]=#{extra.id}")
    assert @notification.reload.unread?
    refute other.reload.unread?
    refute extra.reload.unread?
    request_api('DeleteNotifications', query: 'id[]=all&q=unread%3Atrue')
    assert_equal [other.id, extra.id].sort, @user.notifications.ids.sort
  end

  test 'counts cover all filtered pages, counting only unread items by repository' do
    create(:notification, user: @user, unread: false, reason: 'mention')
    create(:notification, user: @user, subject_type: 'PullRequest')
    create(:notification)
    result = request_api('ReturnNotifications', params: { q: 'type:issue', per_page: 1 })
    assert_equal 1, result['notifications'].size
    assert_equal({ 'Issue' => 2 }, result['types'])
    assert_equal({ 'mention' => 1, 'subscribed' => 1 }, result['reasons'])
    assert_equal({ 'octobox/octobox' => 1 }, result['unread_repositories'])
  end

  test 'false flags leave the inbox selected and do not override explicit query filters' do
    archived = create(:notification, user: @user, archived: true, starred: true)
    flags = { starred: 'false', archive: 'false' }
    assert_equal [@notification.id], request_api('ReturnNotifications', params: flags)['notifications'].pluck('id')
    assert_equal [archived.id], request_api('ReturnNotifications', params: flags.merge(q: 'archived:true'))['notifications'].pluck('id')
  end

  test 'false flags leave bulk actions on the inbox' do
    starred = create(:notification, user: @user, archived: true, starred: true)
    request_api('DeleteNotifications', query: 'id[]=all&starred=false&archive=false')
    assert_equal [starred.id], @user.notifications.ids
  end

  test 'since excludes the boundary and applies before counting and paging' do
    newer = create(:notification, user: @user, updated_at: @notification.updated_at + 1.second)
    cutoff = @notification.updated_at.in_time_zone('Tokyo').iso8601
    result = request_api('ReturnNotifications', params: { since: cutoff, per_page: 1 })
    assert_equal [newer.id], result['notifications'].pluck('id')
    assert_equal 1, result.dig('pagination', 'total_notifications')
    assert_equal({ 'Issue' => 1 }, result['types'])
    request_api('ReturnNotifications', params: { since: 'yesterday' }, status: 400)
    request_api('ReturnNotifications', params: { since: '2026-02-30T00:00:00Z' }, status: 400)
    request_api('DeleteNotifications', query: 'id[]=all&since=yesterday', status: 400)
    assert_equal 2, @user.notifications.count
  end

  test 'comments are paginated in chronological order and replies go to the comment worker' do
    newest = create(:comment, subject: @subject, body: 'Ready for review')
    create(:comment, subject: @subject, created_at: 1.day.ago)
    result = request_api('ListComments', id: @notification.id, params: { page: 2, per_page: 1 })
    assert_equal [newest.id], result['comments'].pluck('id')
    assert_equal 2, result.dig('pagination', 'total_comments')
    request_api('CreateComment', id: @notification.id, params: { comment: { body: 'I can review this' } }, status: 202)
    reply = @subject.comments.find_by!(body: 'I can review this')
    assert_equal @user.github_login, reply.author
    assert_sidekiq_job_enqueued(CommentWorker, reply.id, @user.id, @subject.id)
  end

  test 'invalid paging and missing settings return JSON errors' do
    create(:comment, subject: @subject)
    request_api('ListComments', id: @notification.id, params: { per_page: 101 }, status: 400)
    request_api('ListComments', id: @notification.id, params: { page: 2 }, status: 404)
    request_api('ReturnNotifications', params: { per_page: 101 }, status: 404)
    request_api('UpdateUser', id: @user.id, params: { user: 'invalid' }, status: 400)
  end

  test 'GitHub failures return a JSON error' do
    Octobox.stubs(:background_jobs_enabled?).returns(false)
    DownloadService.any_instance.stubs(:download).raises(Octokit::BadGateway)
    assert_kind_of String, request_api('SyncCheck', status: 503)['error']
  end

  test 'notification responses follow the published schemas' do
    assert_equal [@notification.id], request_api('ReturnNotifications')['notifications'].pluck('id')
    request_api('StarNotification', id: @notification.id)
    assert @notification.reload.starred?
    request_api('StarNotification', id: 0, status: 404)
    assert_equal 1, request_api('ReturnUnreadCount')['count']
    request_api('SyncCheck')
    request_api('Syncing')
    request_api('MuteNotifications', query: "id[]=#{@notification.id}")
    assert @notification.reload.muted_at
    request_api('ArchiveNotifications', query: "id[]=#{@notification.id}&value=false")
    refute @notification.reload.archived?
  end

  test 'saved search and account changes follow the published schemas' do
    search = @user.pinned_searches.first
    assert_equal search.id, request_api('ReturnPinnedSearch', id: search.id)['id']
    assert_equal 'Renamed', request_api('UpdatePinnedSearch', id: search.id, params: { pinned_search: { name: 'Renamed' } })['name']
    request_api('UpdatePinnedSearch', id: search.id, params: { pinned_search: { name: '' } }, status: 422)
    request_api('DeletePinnedSearch', id: search.id)
    request_api('ReturnPinnedSearch', id: search.id, status: 404)
    request_api('DeleteUser', id: @user.id)
    refute User.exists?(@user.id)
  end

  test 'inline replies require confirmation from GitHub' do
    stub_background_jobs_enabled(value: false)
    endpoint = stub_request(:post, "#{@subject.url}/comments").with(body: { body: 'Reviewed' }.to_json)
      .to_return(status: 201, body: file_fixture('new_comment.json'), headers: { 'Content-Type' => 'application/json' })
      .then.to_return(status: 403)
    params = { comment: { body: 'Reviewed' } }
    request_api('CreateComment', id: @notification.id, params: params, status: 202)
    assert_equal 12345, @subject.comments.sole.github_id
    request_api('CreateComment', id: @notification.id, params: params, status: 502)
    assert_requested endpoint, times: 2
  end

  test 'an inline reply GitHub never received is removed from the thread' do
    stub_background_jobs_enabled(value: false)
    stub_request(:post, "#{@subject.url}/comments").to_timeout
    assert_no_difference 'Comment.count' do
      request_api('CreateComment', id: @notification.id, params: { comment: { body: 'Reviewed' } }, status: 502)
    end
  end

  test 'API tokens are rejected during maintenance' do
    Octobox.config.stubs(:maintenance_mode).returns(true)
    assert_no_difference 'Comment.count' do
      request_api('CreateComment', id: @notification.id, params: { comment: { body: 'Reviewed' } }, status: 401)
    end
    request_api('ReturnNotifications', status: 401)
  end

  test 'thread visibility alone does not grant permission to reply' do
    stub_fetch_subject_enabled(value: false)
    assert_no_difference 'Comment.count' do
      request_api('CreateComment', id: @notification.id, params: { comment: { body: 'Reviewed' } }, status: 403)
    end
  end

  test 'title search and filters return counts only for matching records' do
    create(:notification, user: @user, subject_title: 'Fix pagination', reason: 'mention')
    result = request_api('ReturnNotifications', params: { q: 'inbox:true pagination' })
    assert_equal({ 'mention' => 1 }, result['reasons'])
    empty = request_api('ReturnNotifications', params: { q: 'inbox:true missingword' })
    assert_empty empty['types']
    assert_empty empty['unread_repositories']
  end

  test 'invalid comments and unavailable threads do not create replies' do
    assert_no_difference 'Comment.count' do
      request_api('CreateComment', id: @notification.id, params: { comment: { body: '  ' } }, status: 400)
      stub_include_comments(value: false)
      request_api('ListComments', id: @notification.id, status: 403)
      request_api('CreateComment', id: @notification.id, params: { comment: { body: 'Hello' } }, status: 403)
    end
  end

  test 'notification and comment access requires the owning user token' do
    other = create(:notification, subject: @subject)
    %w[GetNotification ListComments CreateComment].each do |operation|
      request_api(operation, id: other.id, status: 404)
      request_api(operation, id: @notification.id, headers: {}, status: 401)
    end
  end

  def request_api(operation, id: nil, query: nil, params: {}, status: 200, headers: @headers)
    path, verb, action = OPERATIONS.fetch(operation)
    url = path.sub('{id}', id.to_s)
    url += "?#{query}" if query
    process verb.to_sym, url, params: params, headers: headers, as: (:json unless verb == 'get' || query)
    assert_response status
    expected = resolve(action.fetch('responses').fetch(status.to_s))
    unless expected['content']
      assert_empty response.body
      return
    end
    assert_equal 'application/json', response.media_type
    assert_schema expected.dig('content', response.media_type, 'schema'), response.parsed_body
    response.parsed_body
  end

  def resolve(schema)
    schema['$ref'] ? SPEC.dig(*schema['$ref'].split('/').drop(1)) : schema
  end

  def assert_schema(schema, value)
    schema = resolve(schema)
    return if value.nil? && schema['nullable']

    case schema.fetch('type')
    when 'object'
      assert_kind_of Hash, value
      assert_empty schema.fetch('required', []) - value.keys
      value.each do |key, item|
        assert_schema schema.dig('properties', key) || schema.fetch('additionalProperties'), item
      end
    when 'array'
      assert_kind_of Array, value
      value.each { |item| assert_schema schema.fetch('items'), item }
    when 'boolean'
      assert_includes [true, false], value
    when 'integer'
      assert_kind_of Integer, value
    when 'string'
      assert_kind_of String, value
    else
      flunk "Unsupported schema #{schema.inspect}"
    end
  end
end
