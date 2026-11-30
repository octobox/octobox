require 'test_helper'

class PinnedSearchesControllerTest < ActionDispatch::IntegrationTest
  setup do
    stub_fetch_subject_enabled(value: false)
    stub_notifications_request
    stub_comments_requests
    @user = create(:user)
  end

  test 'will render new saved search form' do
    sign_in_as(@user)
    get '/pinned_searches/new'
    assert_response :success
  end

  test 'creates new saved searches' do
    sign_in_as(@user)

    post pinned_searches_path, params: { pinned_search: {name: 'Work', query: 'owner:octobox'} }

    assert_response :redirect
    assert_redirected_to '/settings'
    assert_equal @user.pinned_searches.count, 4

    follow_redirect!
    assert_select '.toast-notice', text: 'Search saved'
    assert_select '.header-flash-messages', count: 0
  end

  test 'shows the form again when a new saved search has no name' do
    sign_in_as(@user)

    post pinned_searches_path, params: { pinned_search: { name: '', query: 'owner:octobox' } }

    assert_response :success
    assert_template 'pinned_searches/new'
    assert_equal 3, @user.pinned_searches.count
  end

  test 'shows the form again when an update removes the query' do
    sign_in_as(@user)
    pinned_search = create(:pinned_search, user: @user)

    patch pinned_search_path(pinned_search), params: { pinned_search: { query: '' } }

    assert_response :success
    assert_select "form[action='#{pinned_search_path(pinned_search)}'] input[name='_method'][value='patch']"
    assert_equal 'inbox:true owner:octobox', pinned_search.reload.query
  end

  test 'will render edit saved search form' do
    sign_in_as(@user)
    pinned_search = create(:pinned_search, user: @user)
    get "/pinned_searches/#{pinned_search.id}/edit"
    assert_response :success
  end

  test 'will only render edit for saved searches owned by the current user' do
    sign_in_as(@user)
    other_user = create(:user)
    pinned_search = create(:pinned_search, user: other_user)
    assert_raises ActiveRecord::RecordNotFound do
      get "/pinned_searches/#{pinned_search.id}/edit"
      assert_response :not_found
    end
  end

  test 'updates saved searches' do
    sign_in_as(@user)
    pinned_search = create(:pinned_search, user: @user)
    put pinned_search_path(pinned_search), params: { pinned_search: {name: 'Work', query: pinned_search.query + " type:issue"} }

    assert_response :redirect
    assert_redirected_to '/settings'
    assert_equal 'Search updated', flash[:toast]
    pinned_search.reload

    assert_equal pinned_search.query, "inbox:true owner:octobox type:issue"
  end

  test 'keeps the edit heading when an update is invalid' do
    sign_in_as(@user)
    pinned_search = create(:pinned_search, user: @user)

    put pinned_search_path(pinned_search), params: { pinned_search: { name: '' } }

    assert_response :success
    assert_select 'h5.card-header', text: /Editing saved search/
  end

  test 'will only update saved searches owned by the current user' do
    sign_in_as(@user)
    other_user = create(:user)
    pinned_search = create(:pinned_search, user: other_user)
    assert_raises ActiveRecord::RecordNotFound do
      put pinned_search_path(pinned_search), params: { pinned_search: {name: 'Work', query: pinned_search.query + " type:issue"} }
      assert_response :not_found
    end
  end

  test 'will delete a saved search' do
    sign_in_as(@user)
    pinned_search = create(:pinned_search, user: @user)
    delete "/pinned_searches/#{pinned_search.id}"
    assert_response :redirect
    assert_redirected_to '/settings'
    assert_equal 'Search deleted', flash[:toast]
    assert_equal @user.pinned_searches.count, 3
  end

  test 'will only delete saved searches owned by the current user' do
    sign_in_as(@user)
    other_user = create(:user)
    pinned_search = create(:pinned_search, user: other_user)
    assert_raises ActiveRecord::RecordNotFound do
      delete "/pinned_searches/#{pinned_search.id}"
      assert_response :not_found
    end

    assert_equal other_user.pinned_searches.count, 4
  end

  test 'will redirect index page requests to settings' do
    sign_in_as(@user)
    get '/pinned_searches'
    assert_response :redirect
    assert_redirected_to '/settings'
  end

  test 'will redirect show page requests to settings' do
    sign_in_as(@user)
    get '/pinned_searches/1'
    assert_response :redirect
    assert_redirected_to '/settings'
  end

  test 'will show json for json format' do
    pinned_search = create(:pinned_search, user: @user)

    sign_in_as(@user)
    get "/pinned_searches/#{pinned_search.id}.json"
    assert_response :success
    assert_template 'api/pinned_searches/show', file: 'api/pinned_searches/show.json.jbuilder'

    expected_attributes = {
      'id'      => pinned_search.id,
      'user_id' => pinned_search.user_id,
      'query'   => pinned_search.query,
      'name'    => pinned_search.name,
      'count'   => 0,
    }
    actual_response = JSON.parse(@response.body)
    expected_attributes.each do |attribute, value|
      assert_equal value, actual_response[attribute],
        "Expected pinned_search.#{attribute} to be #{value}, but it was #{actual_response[value]}. Full response: #{actual_response}"
    end
  end

  test 'will list pinned_searches as json for json format' do
    pinned_search = create(:pinned_search, user: @user)

    sign_in_as(@user)
    get "/pinned_searches.json"
    assert_response :success
    assert_template 'pinned_searches/index', file: 'api/pinned_searches/index.json.jbuilder'

    actual_response = JSON.parse(@response.body)
    assert_equal actual_response.length, 1
  end
end
