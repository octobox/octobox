# frozen_string_literal: true

require 'application_system_test_case'

class NotificationActionsTest < ApplicationSystemTestCase
  setup do
    @user = create(:user, disable_confirmations: true)
    @notification1 = create(:notification, user: @user, subject_title: 'Action test one')
    @notification2 = create(:notification, user: @user, subject_title: 'Action test two')
    @notification3 = create(:notification, user: @user, subject_title: 'Action test three')
    sign_in_as(@user)
  end

  test 'clicking checkbox shows bulk action buttons' do
    assert_no_selector 'button.archive_selected', visible: true

    toggle_notification_checkbox(@notification1.id)
    assert_selector "#notification-#{@notification1.id} input:checked"
    assert_selector 'button.archive_selected', visible: true
  end

  test 'shift-click selects and clears the rows between checkboxes' do
    boxes = all('.notification-checkbox input', count: 3)
    boxes.first.click
    boxes.last.click(:shift)
    assert_selector '.notification-checkbox input:checked', count: 3

    boxes.last.click
    boxes.first.click(:shift)
    assert_no_selector '.notification-checkbox input:checked'
    assert_no_selector 'button.archive_selected'
  end

  test 'reloads the page when its CSRF token no longer matches the session' do
    ActionController::Base.allow_forgery_protection = true
    visit root_path
    page.execute_script("document.querySelector('meta[name=\"csrf-token\"]').content = 'stale'; document.body.dataset.stale = 'true'")
    assert_selector 'body[data-stale]'

    find("#notification-#{@notification1.id} .toggle-star").click

    assert_no_selector 'body[data-stale]'
    assert_text 'Action test one'
    refute @notification1.reload.starred
  ensure
    ActionController::Base.allow_forgery_protection = false
  end

  test 'select all across pages shows its counts and state on a small screen' do
    page.current_window.resize_to(390, 800)
    visit root_path(per_page: 2)
    toggle_select_all

    button = find('button.select_all')
    assert_equal '2 | 3', button.text.squish
    refute_includes button[:class], 'active'

    page.execute_script("document.querySelector('button.select_all').click()")

    assert_selector 'button.select_all.all_selected.active'
    icon_matches_text = page.evaluate_script("getComputedStyle(document.querySelector('button.select_all .octicon')).fill === getComputedStyle(document.querySelector('button.select_all')).color")
    assert icon_matches_text
  end

  test 'deselecting a row cancels select all across pages' do
    visit root_path(per_page: 2)
    toggle_select_all
    page.execute_script("document.querySelector('button.select_all').click()")
    assert_selector 'button.select_all.all_selected', visible: :all

    toggle_notification_checkbox(first('tr.notification')[:id].delete_prefix('notification-'))

    assert_no_selector 'button.select_all.all_selected', visible: :all
  end

  test 'pressing a twice selects all across pages' do
    visit root_path(per_page: 2)

    send_keys 'a'
    assert_selector 'button.select_all'
    assert_no_selector 'button.select_all.all_selected'

    send_keys 'a'
    assert_selector 'button.select_all.all_selected'

    send_keys 'a'
    assert_no_selector 'button.select_all.all_selected', visible: :all
    assert_no_selector 'tr.notification input:checked', visible: :all
  end

  test 'select all checkbox checks all rows' do
    toggle_select_all
    sleep 0.1

    all('tr.notification', minimum: 1).each do |row|
      checkbox = row.find('input[type="checkbox"]', visible: :all)
      assert checkbox.checked?
    end
  end

  test 'star click toggles star state' do
    notification = @notification1
    refute notification.starred

    row = find("#notification-#{notification.id}")
    star = row.find('.toggle-star')
    assert_includes star[:class], 'star-inactive'

    star.click
    sleep 0.5

    star = row.find('.toggle-star')
    assert_includes star[:class], 'star-active'

    notification.reload
    assert notification.starred
  end

  test 'archive action works on selected notifications' do
    toggle_notification_checkbox(@notification1.id)
    sleep 0.1

    click_button class: 'archive_selected'

    assert_no_text 'Action test one', wait: 5
    assert_text 'Action test two'

    @notification1.reload
    assert @notification1.archived
  end

  test 'archiving a notification keeps the notification list scroll position' do
    create_list(:notification, 60, user: @user)
    page.current_window.resize_to(1200, 500)
    visit '/?per_page=100'

    toggle_notification_checkbox(@notification1.id)
    page.execute_script("document.querySelector('.flex-main').scrollTop = 800")
    scroll_top = page.evaluate_script("document.querySelector('.flex-main').scrollTop")
    assert_operator scroll_top, :>, 0

    click_button class: 'archive_selected'

    assert_no_selector "#notification-#{@notification1.id}", wait: 5
    assert_equal scroll_top, page.evaluate_script("document.querySelector('.flex-main').scrollTop")
  ensure
    page.current_window.resize_to(1400, 900)
  end

  test 'undo link survives the list refresh and restores archived notifications' do
    toggle_notification_checkbox(@notification1.id)
    sleep 0.1

    click_button class: 'archive_selected'

    assert_no_text 'Action test one', wait: 5
    assert_text 'Action test two'
    assert @notification1.reload.archived

    assert_no_selector '.header-flash-messages'
    assert_equal 'fixed', page.evaluate_script("getComputedStyle(document.querySelector('.toast-notice')).position")
    toast = find('.toast-notice', text: 'Archived.')
    assert_match(/\Argb\(/, toast.evaluate_script('getComputedStyle(this).backgroundColor'))
    within toast do
      click_link 'Undo'
    end

    assert_selector '.toast-notice', text: 'Undone.', wait: 5
    assert_no_selector '.header-flash-messages'
    assert_text 'Action test one'
    refute @notification1.reload.archived
  end

  test 'unchecking all checkboxes hides bulk action buttons' do
    toggle_notification_checkbox(@notification1.id)
    sleep 0.1
    assert_selector 'button.archive_selected', visible: true

    toggle_notification_checkbox(@notification1.id)
    sleep 0.1
    assert_no_selector 'button.archive_selected', visible: true
  end
end
