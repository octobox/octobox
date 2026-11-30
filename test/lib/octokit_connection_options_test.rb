# frozen_string_literal: true
require 'test_helper'

class OctokitConnectionOptionsTest < ActiveSupport::TestCase
  test 'building one client connection leaves the options of other clients alone' do
    first = Octobox.octokit_client(access_token: 'first')
    second = Octobox.octokit_client(access_token: 'second')

    first.agent

    refute second.connection_options.key?(:builder)
    refute Octokit.connection_options.key?(:builder)
  end

  test 'clients are only created through Octobox.octokit_client' do
    files = Dir[Rails.root.join('{app,lib}/**/*.rb')].select { |file| File.read(file).include?('Octokit::Client.new') }

    assert_equal [Rails.root.join('lib/octobox.rb').to_s], files
  end
end
