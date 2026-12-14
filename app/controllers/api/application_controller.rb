class Api::ApplicationController < ApplicationController
  skip_forgery_protection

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

    @current_user ||= authenticate_with_http_token { |token, _| User.find_by(api_token: token) }
  end
end
