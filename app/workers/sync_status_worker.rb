# frozen_string_literal: true

class SyncStatusWorker
  include Sidekiq::Worker
  sidekiq_options queue: :sync_subjects, lock: :until_and_while_executing, on_conflict: { server: :reschedule }

  DEBOUNCE = 10.seconds

  # The lock is held while the job is scheduled, so a burst of events runs one sync.
  def self.debounce(sha, repository_full_name)
    if Octobox.background_jobs_enabled?
      perform_in(DEBOUNCE, sha, repository_full_name)
    else
      perform_async_if_configured(sha, repository_full_name)
    end
  end

  def perform(sha, repository_full_name)
    Subject.sync_status(sha, repository_full_name)
  end
end
