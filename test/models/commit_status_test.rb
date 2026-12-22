# frozen_string_literal: true
require 'test_helper'

class CommitStatusTest < ActiveSupport::TestCase
  SHA = 'a10867b14bb761a232cd80139fbd4c0d33264240'

  def fetch(legacy_state, runs)
    json = { 'Content-Type' => 'application/json' }
    statuses = legacy_state ? [{ state: legacy_state }] : []
    stub_request(:get, %r{/commits/\w+/status})
      .to_return(body: { state: legacy_state || 'pending', statuses: statuses }.to_json, headers: json)
    stub_request(:get, %r{/commits/\w+/check-runs})
      .to_return(body: { total_count: runs.size, check_runs: runs }.to_json, headers: json)
    CommitStatus.fetch(Octobox.octokit_client(access_token: 'token'), 'octobox/octobox', SHA)
  end

  test 'a failing check outweighs a passing commit status and a running check' do
    runs = [{ status: 'completed', conclusion: 'cancelled' }, { status: 'in_progress', conclusion: nil }]
    assert_equal 'failure', fetch('success', runs)
  end

  test 'a failing commit status outweighs passing checks' do
    assert_equal 'failure', fetch('failure', [{ status: 'completed', conclusion: 'success' }])
  end

  test 'a running check keeps the commit pending' do
    runs = [{ status: 'completed', conclusion: 'success' }, { status: 'queued', conclusion: nil }]
    assert_equal 'pending', fetch('success', runs)
  end

  test 'a stale check counts as failing' do
    assert_equal 'failure', fetch(nil, [{ status: 'completed', conclusion: 'stale' }])
  end

  test 'skipped and neutral checks count as passing' do
    runs = [{ status: 'completed', conclusion: 'skipped' }, { status: 'completed', conclusion: 'neutral' }]
    assert_equal 'success', fetch(nil, runs)
  end
end
