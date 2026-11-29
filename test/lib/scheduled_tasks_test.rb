require 'test_helper'
require 'rake'

class ScheduledTasksTest < ActiveSupport::TestCase
  TASKS = %w[
    opencollective:sync_supporters
    marketplace:sync_subscriptions
    tasks:sync_installations
    tasks:cleanup_unique_jobs
  ].freeze

  setup do
    Rails.application.load_tasks unless Rake::Task.task_defined?(TASKS.first)
    @redis = mock('redis')
    Sidekiq.stubs(:redis).yields(@redis)
  end

  teardown do
    Sidekiq.unstub(:redis)
  end

  test 'app.json schedules each task' do
    commands = JSON.parse(Rails.root.join('app.json').read).fetch('cron').map { |entry| entry.fetch('command') }

    assert_equal TASKS.map { |task| "bundle exec rake #{task}" }, commands
    TASKS.each { |task| assert Rake::Task.task_defined?(task), task }
  end

  test 'scheduled tasks do nothing outside octobox.io' do
    Octobox.stubs(:io?).returns(false)
    Octobox::OpenCollective.expects(:sync).never
    SubscriptionPlan.expects(:github).never
    AppInstallation.expects(:sync_all).never
    @redis.expects(:keys).never

    TASKS.each { |task| Rake::Task[task].execute }
  end

  test 'scheduled tasks run on octobox.io' do
    Octobox.stubs(:io?).returns(true)
    Octobox::OpenCollective.expects(:sync).at_least_once
    SubscriptionPlan.expects(:github).at_least_once.returns(SubscriptionPlan.none)
    AppInstallation.expects(:sync_all).at_least_once
    @redis.expects(:keys).with('uniquejobs:*').at_least_once.returns(['uniquejobs:a'])
    @redis.expects(:del).with('uniquejobs:a').at_least_once

    TASKS.each { |task| Rake::Task[task].execute }
  end
end
