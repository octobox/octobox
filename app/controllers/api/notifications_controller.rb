class Api::NotificationsController < Api::ApplicationController
  include NotificationsConcern

  before_action :authenticate_user!
  before_action :drop_false_view_flags

  # Return a listing of notifications, including a summary of unread repos, notification reasons, and notification types
  #
  # :category: Notifications CRUD
  #
  # ==== Parameters
  #
  # * +:page+ - The page you would like to request
  # * +:per_page+ - The number of results you would like to return per page. Max 100, default 20.
  # * +:starred+ - Return only the user's starred notifications
  # * +:archive+ - Return only the user's archived notifications
  # * +:q+ - Search by title and filters such as inbox:true reason:mention
  # * +:since+ - Only include notifications updated after this RFC 3339 timestamp
  #
  # ==== Notes
  #
  # If the +:per_page+ parameter is set to more than 100, a 404 will be returned
  #
  # ==== Example
  #
  # <code>GET api/notifications.json</code>
  #
  #   {
  #      "pagination" : {
  #         "total_notifications" : 1,
  #         "page" : 1,
  #         "total_pages" : 1,
  #         "per_page" : 20
  #      },
  #      "types" : {
  #         "PullRequest" : 1,
  #      },
  #      "reasons" : {
  #         "mention" : 1
  #      },
  #      "unread_repositories" : {
  #         "octobox/octobox" : 1
  #      },
  #      "notifications" : [
  #         {
  #            "id" : 29,
  #            "github_id" :  320,
  #            "reason" :  "mention",
  #            "unread" :  true,
  #            "archived" :  false,
  #            "starred" :  false,
  #            "url" : "https://api.github.com/notifications/threads/320",
  #            "web_url" : "https://github.com/octobox/octobox/pull/320",
  #            "last_read_at" : "2017-02-20 22:26:11 UTC",
  #            "created_at" : "2017-02-22T15:49:33.750Z",
  #            "updated_at" : "2017-02-22T15:40:21.000Z",
  #            "subject":{
  #               "title" : "Add JSON API",
  #               "url" : "https://api.github.com/repos/octobox/octobox/pulls/320",
  #               "type" : "PullRequest",
  #               "state" : "merged"
  #            },
  #            "repo":{
  #               "id": 320,
  #               "name" : "octobox/octobox",
  #               "owner" : "octobox",
  #               "repo_url" : "https://github.com/octobox/octobox"
  #            }
  #         }
  #      ]
  #   }
  #
  def index
    scope = load_notifications(notifications_for_presentation.newest.order(id: :desc))
    return if performed?

    @types, @reasons, @unread_repositories = scope.api_facet_counts
  end

  # GET /api/notifications/:id.json returns a notification without marking it read.
  def show
    find_notification
    render :lookup
  end

  # Star a notification
  #
  # :category: Notifications Actions
  #
  # ==== Example
  #
  # <code>POST api/notifications/:id/star.json</code>
  #   HEAD 200
  #
  def star
    find_notification
    @notification.update_columns starred: !@notification.starred?
    head :ok
  end

  # Check if user is synchronizing notifications with GitHub
  #
  # ==== Example
  #
  # <code>POST api/notifications/syncing.json</code>
  #   {"error":null} 200 (ok)
  #
  # <code>POST api/notifications/syncing.json</code>
  #   {} 423 (locked)
  #
  def syncing
    if current_user.syncing?
      render json: {}, status: :locked
    else
      render json: { error: Sidekiq::Status::get(current_user.sync_job_id, :exception) }, status: :ok
    end
  end

  # Synchronize notifications with GitHub
  #
  # :category: Notifications Actions
  #
  # ==== Example
  #
  # <code>POST api/notifications/sync.json</code>
  #   {} 200
  #
  def sync
    if Octobox.background_jobs_enabled?
      current_user.sync_notifications
    else
      current_user.sync_notifications_in_foreground
    end

    render json: {}
  end

  # Return a count for the number of unread notifications
  #
  # :category: Notifications CRUD
  #
  # ==== Example
  #
  # <code>GET api/notifications/unread_count.json</code>
  #   { "count" : 1 }
  #
  def unread_count
    render json: { 'count' => user_unread_count }
  end

  # Find a notification by it's subject url
  #
  # ==== Parameters
  #
  # * +:url+ - github url of subject
  #
  # ==== Example
  #
  # <code>GET api/notifications/lookup.json</code>
  # {
  #    "id" : 29,
  #    "github_id" :  320,
  #    "reason" :  "mention",
  #    "unread" :  true,
  #    "archived" :  false,
  #    "starred" :  false,
  #    "url" : "https://api.github.com/notifications/threads/320",
  #    "web_url" : "https://github.com/octobox/octobox/pull/320",
  #    "last_read_at" : "2017-02-20 22:26:11 UTC",
  #    "created_at" : "2017-02-22T15:49:33.750Z",
  #    "updated_at" : "2017-02-22T15:40:21.000Z",
  #    "subject":{
  #       "title" : "Add JSON API",
  #       "url" : "https://api.github.com/repos/octobox/octobox/pulls/320",
  #       "type" : "PullRequest",
  #       "state" : "merged"
  #    },
  #    "repo":{
  #       "id": 320,
  #       "name" : "octobox/octobox",
  #       "owner" : "octobox",
  #       "repo_url" : "https://github.com/octobox/octobox"
  #    }
  # }
  #
  def lookup
    if params[:url].present?
      url = Octobox::SubjectUrlParser.new(params[:url]).to_api_url
      @notification = current_user.notifications.where(subject_url: url).first
      render json: {} if @notification.nil?
    else
      render json: {}
    end
  end

  # Mute selected notifications, this will also archive them
  #
  # :category: Notifications Actions
  #
  # ==== Parameters
  #
  # * +:id+ - An array of IDs of notifications you'd like to mute. Use id[]=all for every match. Selected notifications will be muted
  #
  # ==== Example
  #
  # <code>POST api/notifications/mute_selected.json?id[]=all</code>
  #   HEAD 200
  #
  def mute_selected
    Notification.mute(selected_notifications)
    head :ok
  end

  # Archive selected notifications
  #
  # :category: Notifications Actions
  #
  # ==== Parameters
  #
  # * +:id+ - An array of IDs of notifications you'd like to archive. Use id[]=all for every match. Selected notifications will be archived
  #
  # ==== Example
  #
  # <code>POST api/notifications/archive_selected.json?id[]=all</code>
  #   HEAD 200
  #
  def archive_selected
    Notification.archive(selected_notifications, params[:value])
    head :ok
  end

  # Mark selected notifications as read
  #
  # :category: Notifications Actions
  #
  # ==== Parameters
  #
  # * +:id+ - An array of IDs of notifications you'd like to mark as read. Use id[]=all for every match. Selected notifications will be marked as read
  #
  # ==== Example
  #
  # <code>POST api/notifications/mark_read_selected.json?id[]=all</code>
  #   HEAD 200
  #
  def mark_read_selected
    Notification.mark_read(selected_notifications)
    head :ok
  end

  # Delete selected notifications
  #
  # :category: Notifications Actions
  #
  # ==== Parameters
  #
  # * +:id+ - An array of IDs of notifications you'd like to delete. Use id[]=all for every match. Selected notifications will be deleted
  #
  # ==== Example
  #
  # <code>POST api/notifications/delete_selected.json?id[]=all</code>
  #   HEAD 200
  #
  def delete_selected
    selected_notifications.delete_all
    head :ok
  end

  private

  def drop_false_view_flags
    %i[starred archive].each do |key|
      params.delete(key) if ActiveModel::Type::Boolean.new.cast(params[key]) == false
    end
  end

  def current_notifications(scope = notifications_for_presentation)
    scope = super
    return scope unless params.key?(:since)

    scope.where('notifications.updated_at > ?', since_time)
  end

  def since_time
    # Time.zone.rfc3339 rolls impossible dates such as February 30 forward.
    DateTime.rfc3339(params[:since].to_s).in_time_zone
  rescue ArgumentError
    raise ActionController::ParameterMissing, :since
  end

  def restrict_per_page
    per_page = per_page_param || DEFAULT_PER_PAGE

    return DEFAULT_PER_PAGE if per_page < 1
    raise ActiveRecord::RecordNotFound if per_page > 100

    per_page
  end
end
