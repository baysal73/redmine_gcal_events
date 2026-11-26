# frozen_string_literal: true

require File.expand_path('../../../../test/test_helper', __dir__)

class RedmineGcalEventsControllerTest < Redmine::ControllerTest
  fixtures :users, :email_addresses, :roles, :projects, :members, :member_roles, :enabled_modules, :trackers, :projects_trackers,
           :issue_statuses, :enumerations, :issues, :custom_fields, :custom_values, :custom_fields_trackers, :custom_fields_projects

  def setup
    @request.session[:user_id] = 1
    @event = RedmineGcalEvent.create!(title: 'Planning', starts_at: Time.utc(2026, 5, 12, 9), ends_at: Time.utc(2026, 5, 12, 10), author_id: 1)
  end

  def test_every_view_renders
    %w[month week day list].each do |view|
      get :index, params: { view: view, date: '2026-05-12', from: '2026-05-01' }
      assert_response :success, view
      assert_includes response.body, 'Planning', view
    end
  end

  def test_index_requires_login
    @request.session[:user_id] = nil
    get :index
    assert_response :redirect
  end

  def test_a_normal_user_without_the_permission_is_refused
    @request.session[:user_id] = 2
    get :index
    assert_response :forbidden
  end

  def test_create_update_and_delete
    get :new
    assert_response :success
    assert_difference 'RedmineGcalEvent.count', 1 do
      post :create, params: { event: { title: 'Review', all_day: '0', starts_at: '2026-05-20 14:00', ends_at: '2026-05-20 15:00' } }
    end
    ev = RedmineGcalEvent.order(:id).last
    get :show, params: { id: ev.id }
    assert_response :success
    get :edit, params: { id: ev.id }
    assert_response :success
    patch :update, params: { id: ev.id, event: { title: 'Review 2' } }
    assert_equal 'Review 2', ev.reload.title
    assert_difference 'RedmineGcalEvent.count', -1 do
      delete :destroy, params: { id: ev.id }
    end
  end

  def test_sync_and_connection_test_are_for_admins
    @request.session[:user_id] = 2
    post :sync_now
    assert_response :forbidden
  end
end
