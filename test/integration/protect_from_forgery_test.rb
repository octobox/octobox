require 'test_helper'

class ProtectFromForgeryTest < ActionDispatch::IntegrationTest
  setup do
    ActionController::Base.allow_forgery_protection = true
  end

  teardown do
    ActionController::Base.allow_forgery_protection = false
  end

  test "responds with unauthorized if a json request is made without key" do
    post "/notifications/sync.json"
    assert_response :unauthorized
  end

  test "responds with unauthorized if a fetch request is made without key" do
    post "/notifications/mark_read_selected", headers: { 'X-Requested-With' => 'XMLHttpRequest' }
    assert_response :unauthorized
  end

  test "redirects with an error if a form is submitted without key" do
    post "/notifications/mark_read_selected"
    assert_redirected_to root_path
    assert_equal 'Your session has expired. Please try again.', flash[:error]
  end

  test "doesn't raise an exception if request is made with custom API header" do
    post "/notifications/sync.json", headers: { ApplicationController::API_HEADER => 'true' }
    assert_response :unauthorized
  end
end
