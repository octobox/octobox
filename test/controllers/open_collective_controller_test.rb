# frozen_string_literal: true
require 'test_helper'

class OpenCollectiveControllerTest < ActionDispatch::IntegrationTest
  setup do
    Octobox.stubs(:io?).returns(true)
    stub_notifications_request
    stub_repository_request
    stub_comments_requests
    stub_fetch_subject_enabled(value: false)
    @transaction_uuid = 'dfc7e8a6-4c89-4935-b95c-1a2e5f63b1db'
    @callback_path = "/opencollective?orderId=578828&status=ACTIVE&transactionid=13662810&transactionIdV2=#{@transaction_uuid}"
    @plan = create(:subscription_plan, name: 'Open Collective Individual')
    @user = create(:user)
    @response_body = Oj.load(file_fixture('oc_transaction.json').read)
    @transaction = @response_body['data']['transaction']
    @transaction['createdAt'] = 2.minutes.ago.utc.iso8601(3)
  end

  def stub_transaction(body: Oj.dump(@response_body))
    stub_request(:post, 'https://api.opencollective.com/graphql/v2')
      .with(body: hash_including('variables' => { 'id' => @transaction_uuid }))
      .to_return({ status: 200, body: body })
  end

  test 'route is only available on octobox.io' do
    sign_in_as(@user)
    Octobox.stubs(:io?).returns(false)
    get @callback_path
    assert_response :redirect
    assert_redirected_to '/422'
    assert_equal 'This page is only available on https://octobox.io', flash[:error]
  end

  test 'logged out visitor gets directed to login page' do
    get @callback_path
    assert_response :redirect
    refute @user.has_personal_plan?
  end

  test 'logged in visitor gets account upgraded' do
    sign_in_as(@user)
    stub_transaction

    get @callback_path
    assert_response :redirect
    assert_redirected_to '/'
    assert @user.has_personal_plan?
    assert_equal 13662810, SubscriptionPurchase.find_by(account_id: @user.github_id).oc_transactionid
  end

  test 'the same transaction cannot be used twice' do
    stub_transaction
    sign_in_as(@user)
    get @callback_path
    assert @user.has_personal_plan?

    other_user = create(:user)
    sign_in_as(other_user)
    get @callback_path
    assert_redirected_to '/pricing'
    refute other_user.has_personal_plan?
  end

  test 'logged in visitor doesnt get upgraded if api errors' do
    sign_in_as(@user)
    stub_transaction(body: file_fixture('oc_error.json').read)

    get @callback_path
    assert_response :redirect
    assert_redirected_to '/pricing'
    refute @user.has_personal_plan?
  end

  test 'rejects a missing transaction id without calling the api' do
    sign_in_as(@user)

    get '/opencollective?orderId=578828&status=ACTIVE'
    assert_response :redirect
    assert_redirected_to '/pricing'
    refute @user.has_personal_plan?
  end

  test 'rejects a malformed transaction id without calling the api' do
    sign_in_as(@user)

    get "/opencollective?transactionIdV2=#{@transaction_uuid}%22%20OR%201"
    assert_response :redirect
    assert_redirected_to '/pricing'
    refute @user.has_personal_plan?
  end

  test 'rejects a transaction to another collective' do
    sign_in_as(@user)
    @transaction['toAccount']['slug'] = 'other-project'
    stub_transaction

    get @callback_path
    assert_redirected_to '/pricing'
    refute @user.has_personal_plan?
  end

  test 'rejects a debit transaction' do
    sign_in_as(@user)
    @transaction['type'] = 'DEBIT'
    stub_transaction

    get @callback_path
    assert_redirected_to '/pricing'
    refute @user.has_personal_plan?
  end

  test 'rejects a transaction under the plan price' do
    sign_in_as(@user)
    @transaction['amount']['valueInCents'] = 500
    stub_transaction

    get @callback_path
    assert_redirected_to '/pricing'
    refute @user.has_personal_plan?
  end

  test 'rejects a transaction over an hour old' do
    sign_in_as(@user)
    @transaction['createdAt'] = 2.hours.ago.utc.iso8601(3)
    stub_transaction

    get @callback_path
    assert_redirected_to '/pricing'
    refute @user.has_personal_plan?
  end
end
