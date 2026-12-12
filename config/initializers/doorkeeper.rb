class OAuthSecretHash < Doorkeeper::SecretStoring::Base
  def self.transform_secret(secret)
    Digest::SHA512.hexdigest(secret)
  end
end

module OAuthSecretGenerator
  def self.generate(_options = {})
    SecureRandom.urlsafe_base64(64)
  end
end

Doorkeeper.configure do
  orm :active_record

  resource_owner_authenticator do
    user = User.find_by(id: cookies.signed[:user_id]) unless Octobox.maintenance_mode?
    if user&.access_token.present?
      user
    else
      redirect_to login_path(origin: request.fullpath)
    end
  end

  grant_flows %w[authorization_code]
  force_pkce
  pkce_code_challenge_methods %w[S256]
  validate_client_before_resource_owner_authentication
  enforce_content_type
  access_token_methods :from_bearer_authorization
  allow_token_introspection false

  default_scopes :read
  optional_scopes :write, :comment, :sync
  enforce_configured_scopes

  authorization_code_expires_in 5.minutes
  access_token_expires_in 1.hour
  use_refresh_token
  access_token_generator 'OAuthSecretGenerator'
  application_secret_generator 'OAuthSecretGenerator'
  hash_token_secrets using: 'OAuthSecretHash'
  hash_application_secrets using: 'OAuthSecretHash'
end
