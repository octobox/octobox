# frozen_string_literal: true

class CommitStatus
  WORST_FIRST = %w[failure pending success].freeze
  FAILED_CONCLUSIONS = %w[failure timed_out cancelled action_required startup_failure stale].freeze

  def self.fetch(client, repository, sha)
    states = [legacy_status(client, repository, sha), checks_status(client, repository, sha)]
    WORST_FIRST.find { |state| states.include?(state) }
  end

  def self.checks_status(client, repository, sha)
    runs = client.check_runs_for_ref(repository, sha, per_page: 100).check_runs
    return if runs.empty?
    return 'failure' if runs.any? { |run| FAILED_CONCLUSIONS.include?(run.conclusion) }

    runs.all? { |run| run.status == 'completed' } ? 'success' : 'pending'
  rescue Octokit::Forbidden => e
    # A plain 403 is a missing Checks permission; rate limits and suspensions are subclasses.
    raise unless e.instance_of?(Octokit::Forbidden)
  end

  def self.legacy_status(client, repository, sha)
    status = client.combined_status(repository, sha)
    status.state unless status.state == 'pending' && status.statuses.empty?
  end
end
