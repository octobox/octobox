# frozen_string_literal: true
class UsersController < ApplicationController
  include UsersConcern

  before_action :ensure_correct_user

  def profile
    render 'api/users/profile'
  end

  def extension
    @return_to = safe_return_to(params[:return_to])
  end

  def safe_return_to(url)
    domain = Octobox.config.github_domain
    return domain unless url.present? && url.start_with?("#{domain}/")
    url
  end

  def edit
    counts = current_user.notifications.group(:repository_full_name, :repository_owner_name).count
    repo_counts = Hash.new(0)
    org_counts = Hash.new(0)
    counts.each do |(full_name, owner_name), count|
      repo_counts[full_name] += count
      org_counts[owner_name] += count
    end
    @total = counts.sum(&:last)
    @most_active_repos = repo_counts.sort_by(&:last).reverse.first(10)
    @most_active_orgs = org_counts.sort_by(&:last).reverse.first(10)
    @pinned_search = PinnedSearch.new(query: params[:q])
  end

  def update
    if current_user.update(update_user_params)
      if params[:user][:regenerate_api_token]
        current_user.regenerate_api_token
      end

      respond_to do |format|
        format.html { redirect_back(fallback_location: root_path, flash: { toast: 'Settings updated' }) }
        format.json { head :ok }
      end
    else
      respond_to do |format|
        format.html do
          flash[:error] = 'Could not update your account'
          flash[:alert] = current_user.errors.full_messages.to_sentence
          redirect_to :settings
        end
        format.json { render json: { errors: current_user.errors.full_messages.to_sentence }, status: :unprocessable_content }
      end
    end
  end

  def destroy
    user = User.find(current_user.id)
    github_login = user.github_login
    user.destroy

    respond_to do |format|
      format.html do
        flash[:toast] = "User deleted: #{github_login}"
        redirect_to root_path
      end
      format.json { head :ok }
    end
  end

  def export
    headers['Content-Type'] = 'application/json; header=present'
    headers['Content-Disposition'] = 'attachment; filename=octobox.json'
    self.response_body = NotificationExport.new(current_user.notifications)
  end

  def import
    unless params[:file].present?
      flash[:error] = "Please choose a file to import"
      redirect_to :settings and return
    end

    begin
      data = JSON.parse(params[:file].read)
    rescue JSON::ParserError
      flash[:error] = "Could not import file: invalid JSON"
      redirect_to :settings and return
    end

    current_user.import_notifications(data)
    flash[:toast] = "Import complete"
    redirect_to root_path
  end
end
