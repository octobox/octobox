namespace :opencollective do
	desc "Sync supporters"
  task sync_supporters: :environment do
    next unless Octobox.io?

    Octobox::OpenCollective.sync
  end
end
