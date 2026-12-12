require 'test_helper'

class OAuthProviderTest < ActionDispatch::IntegrationTest
  setup do
    @user = create(:user, last_synced_at: nil)
    @client = Doorkeeper::Application.create!(
      name: 'Inbox reader', confidential: false, redirect_uri: 'https://client.example/callback',
      scopes: 'read write comment sync'
    )
    @verifier = SecureRandom.urlsafe_base64(64)
    @authorization = {
      client_id: @client.uid, redirect_uri: @client.redirect_uri, response_type: 'code',
      state: SecureRandom.hex, code_challenge_method: 'S256',
      code_challenge: Base64.urlsafe_encode64(Digest::SHA256.digest(@verifier), padding: false)
    }
  end

  test 'a browser session is required and login returns to consent' do
    get '/oauth/authorize', params: @authorization, headers: bearer(@user.api_token)
    assert_response :redirect
    origin = request.fullpath
    follow_redirect!
    assert_select 'form[action="/auth/github"] input[name=origin]' do |inputs|
      assert_equal origin, inputs.first['value']
    end
    OmniAuth.config.mock_auth[:github].uid = @user.github_id
    post '/auth/github', params: { origin: origin }
    follow_redirect!
    assert_redirected_to origin
    follow_redirect!
    assert_select '#oauth-permissions li', count: 1, text: /Read your profile/
  end

  test 'authorization code flow defaults to read and stores only digests' do
    sign_in_as(@user)
    code = authorize_client
    assert_equal Digest::SHA512.hexdigest(code), Doorkeeper::AccessGrant.sole.token
    tokens = exchange(code)
    record = Doorkeeper::AccessToken.sole
    assert_equal Digest::SHA512.hexdigest(tokens.fetch('access_token')), record.token
    assert_equal Digest::SHA512.hexdigest(tokens.fetch('refresh_token')), record.refresh_token
    assert_equal 64, Base64.urlsafe_decode64(tokens['access_token']).bytesize
    headers = bearer(tokens['access_token'])
    get '/api/users/profile.json', headers: headers
    assert_response :ok
    assert_equal @user.id, response.parsed_body.dig('user', 'id')
    get '/api/notifications.json', headers: headers
    assert_response :ok
    get '/api/notifications/sync', headers: headers
    assert_response :forbidden
    notification = create(:notification, user: @user)
    post "/api/notifications/#{notification.id}/star", headers: headers
    assert_response :forbidden
    refute notification.reload.starred?
    post "/api/notifications/#{notification.id}/comments", headers: headers
    assert_response :forbidden
    travel 2.hours do
      get '/api/users/profile.json', headers: headers
      assert_response :unauthorized
    end
  end

  test 'rotating a refresh token and revoking the application invalidate old credentials' do
    sign_in_as(@user)
    tokens = exchange(authorize_client)
    refresh = { grant_type: 'refresh_token', client_id: @client.uid, refresh_token: tokens['refresh_token'] }
    post '/oauth/token', params: refresh
    assert_response :ok
    rotated = response.parsed_body
    get '/api/users/profile.json', headers: bearer(tokens['access_token'])
    assert_response :unauthorized
    post '/oauth/token', params: refresh
    assert_response :bad_request
    get '/api/users/profile.json', headers: bearer(rotated.fetch('access_token'))
    assert_response :ok
    get '/oauth/authorized_applications'
    assert_select 'td', text: @client.name
    delete "/oauth/authorized_applications/#{@client.id}"
    assert_response :redirect
    get '/api/users/profile.json', headers: bearer(rotated['access_token'])
    assert_response :unauthorized
    post '/oauth/token', params: refresh.merge(refresh_token: rotated['refresh_token'])
    assert_response :bad_request
    get '/api/users/profile.json', headers: bearer(@user.api_token)
    assert_response :ok
  end

  test 'even all scopes exclude user settings, account deletion and notification deletion' do
    sign_in_as(@user)
    headers = bearer(exchange(authorize_client('read write comment sync')).fetch('access_token'))
    notification = create(:notification, user: @user)
    post "/api/notifications/#{notification.id}/star", headers: headers
    assert_response :ok
    assert notification.reload.starred?
    post '/api/notifications/delete_selected', params: { id: [notification.id] }, headers: headers
    assert_response :forbidden
    patch "/api/users/#{@user.id}", params: { user: { regenerate_api_token: true } }, headers: headers
    assert_response :forbidden
    delete "/api/users/#{@user.id}", headers: headers
    assert_response :forbidden
    assert_equal @user.api_token, @user.reload.api_token
    assert Notification.exists?(notification.id)
  end

  test 'public clients require S256 and the original verifier' do
    get '/.well-known/oauth-authorization-server'
    assert_equal ['S256'], response.parsed_body['code_challenge_methods_supported']
    sign_in_as(@user)
    assert_no_difference 'Doorkeeper::AccessGrant.count' do
      post '/oauth/authorize', params: @authorization.except(:code_challenge_method, :code_challenge)
      post '/oauth/authorize', params: @authorization.merge(code_challenge_method: 'plain')
      post '/oauth/authorize', params: @authorization.merge(scope: 'admin')
    end
    code = authorize_client
    exchange(code, verifier: SecureRandom.urlsafe_base64(64), status: :bad_request)
    assert_equal 'invalid_grant', response.parsed_body['error']
    assert_empty Doorkeeper::AccessToken.all
  end

  test 'comment permission allows replies without inbox writes or sync' do
    stub_fetch_subject_enabled
    stub_include_comments
    stub_background_jobs_enabled
    sign_in_as(@user)
    headers = bearer(exchange(authorize_client('comment')).fetch('access_token'))
    subject = create(:subject)
    notification = create(:notification, user: @user, subject: subject)
    post "/api/notifications/#{notification.id}/comments", headers: headers, params: { comment: { body: 'Reviewed' } }
    assert_response :accepted
    assert_sidekiq_job_enqueued(CommentWorker, subject.comments.sole.id, @user.id, subject.id)
    post "/api/notifications/#{notification.id}/star", headers: headers
    assert_response :forbidden
    post '/api/notifications/sync', headers: headers
    assert_response :forbidden
  end

  test 'sync permission is independent of read access and revocation ends access' do
    stub_background_jobs_enabled
    sign_in_as(@user)
    tokens = exchange(authorize_client('sync'))
    headers = bearer(tokens.fetch('access_token'))
    get '/api/notifications.json', headers: headers
    assert_response :forbidden
    inline_sidekiq_status do
      post '/api/notifications/sync', headers: headers
      assert_response :ok
      assert_sidekiq_job_enqueued(SyncNotificationsWorker, @user.id)
    end
    post '/oauth/revoke', params: { client_id: @client.uid, token: tokens['access_token'] }
    assert_response :ok
    post '/api/notifications/sync', headers: headers
    assert_response :unauthorized
  end

  test 'OAuth does not authorize web routes or query string credentials' do
    sign_in_as(@user)
    token = exchange(authorize_client('read write')).fetch('access_token')
    get '/logout'
    get '/api/notifications.json', params: { access_token: token }
    assert_response :unauthorized
    get '/notifications.json', headers: bearer(token)
    assert_response :unauthorized
    get '/oauth/authorized_applications', headers: bearer(token)
    assert_redirected_to login_path(origin: '/oauth/authorized_applications')
  end

  test 'registered scopes constrain consent and account deletion removes grants and tokens' do
    @client.update!(scopes: 'read')
    sign_in_as(@user)
    assert_no_difference 'Doorkeeper::AccessGrant.count' do
      post '/oauth/authorize', params: @authorization.merge(scope: 'write')
    end
    exchange(authorize_client)
    @user.destroy!
    assert_empty Doorkeeper::AccessGrant.where(resource_owner_id: @user.id)
    assert_empty Doorkeeper::AccessToken.where(resource_owner_id: @user.id)
  end

  def authorize_client(scope = nil)
    params = @authorization.merge(scope: scope).compact
    get '/oauth/authorize', params: params
    assert_response :ok
    assert_select 'form[action="/oauth/authorize"]'
    post '/oauth/authorize', params: params
    assert_response :redirect
    uri = URI(response.location)
    assert_equal @client.redirect_uri, uri.to_s.split('?').first
    result = Rack::Utils.parse_query(uri.query)
    assert_equal @authorization[:state], result['state']
    result.fetch('code')
  end

  def exchange(code, verifier: @verifier, status: :ok)
    post '/oauth/token', params: {
      grant_type: 'authorization_code', code: code, client_id: @client.uid,
      redirect_uri: @client.redirect_uri, code_verifier: verifier
    }
    assert_response status
    response.parsed_body
  end

  def bearer(token)
    { 'Authorization' => "Bearer #{token}" }
  end
end
