class Api::ApplicationController < ApplicationController
  OAUTH_SCOPES = {
    'api/notifications' => {
      'index' => :read, 'show' => :read, 'lookup' => :read, 'unread_count' => :read, 'syncing' => :read,
      'star' => :write, 'archive_selected' => :write, 'mute_selected' => :write, 'mark_read_selected' => :write,
      'sync' => :sync
    },
    'api/comments' => { 'index' => :read, 'create' => :comment },
    'api/pinned_searches' => { 'index' => :read, 'show' => :read },
    'api/users' => { 'profile' => :read }
  }.freeze

  skip_forgery_protection
  before_action :authorize_oauth_scope

  rescue_from ActiveRecord::RecordNotFound do
    render json: { error: 'not found' }, status: :not_found
  end

  rescue_from ActionController::ParameterMissing do |exception|
    render json: { error: "Missing or invalid parameter: #{exception.param}" }, status: :bad_request
  end

  def handle_exception(exception, status, message = '')
    Rails.logger.error("[#{controller_name}##{action_name}] #{exception.class}: #{exception.message}")
    render json: { error: message }, status: status
  end

  def current_user
    return if Octobox.maintenance_mode?
    return @current_user if defined?(@current_user)

    @current_user = authenticate_with_http_token { |token, _| User.find_by(api_token: token) }
    return @current_user if @current_user || !doorkeeper_token&.accessible?

    @oauth_token = doorkeeper_token
    @current_user = User.find_by(id: @oauth_token.resource_owner_id)
  end

  def authorize_oauth_scope
    return unless @oauth_token

    scope = OAUTH_SCOPES.dig(controller_path, action_name)
    return if scope && @oauth_token.includes_scope?(scope)

    response.set_header('WWW-Authenticate', 'Bearer error="insufficient_scope"')
    render json: { error: 'insufficient_scope' }, status: :forbidden
  end
end
