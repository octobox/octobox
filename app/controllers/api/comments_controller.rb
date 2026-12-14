class Api::CommentsController < Api::ApplicationController
  before_action :load_thread

  rescue_from Pagy::OverflowError do
    render json: { error: 'Page out of range' }, status: :not_found
  end

  # GET /api/notifications/:notification_id/comments.json returns stored comments in chronological order.
  def index
    page = Integer(params.fetch(:page, 1), exception: false)
    limit = Integer(params.fetch(:per_page, 20), exception: false)
    raise ActionController::ParameterMissing, :page unless page&.positive?
    raise ActionController::ParameterMissing, :per_page unless (1..100).cover?(limit)

    pagination, comments = pagy(@subject.comments.order(:created_at, :id), page: page, limit: limit, overflow: :exception)
    render json: {
      pagination: { page: page, per_page: limit, total_comments: pagination.count, total_pages: pagination.pages },
      comments: comments.as_json(
        only: %i[id github_id author body review_state created_at updated_at]
      )
    }
  end

  # POST /api/notifications/:notification_id/comments.json accepts a reply in comment[body].
  def create
    unless current_user.can_comment?(@subject)
      return render json: { error: 'Cannot post to this thread' }, status: :forbidden
    end

    body = params.expect(comment: [:body])[:body]
    raise ActionController::ParameterMissing, :body unless body.is_a?(String) && body.present?

    comment = @subject.comment(current_user, body)
    if Octobox.background_jobs_enabled? || @subject.comments.where(id: comment.id).where.not(github_id: nil).exists?
      head :accepted
    else
      comment.destroy
      render json: { error: 'Could not confirm delivery to GitHub' }, status: :bad_gateway
    end
  end

  def load_thread
    notification = current_user.notifications.find(params[:notification_id])
    unless notification.display_thread? && notification.subject.commentable?
      return render json: { error: 'Thread unavailable' }, status: :forbidden
    end

    @subject = notification.subject
  end
end
