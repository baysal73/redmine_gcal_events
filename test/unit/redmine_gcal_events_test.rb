# frozen_string_literal: true

require File.expand_path('../../../../test/test_helper', __dir__)

class RedmineGcalEventsTest < ActiveSupport::TestCase
  fixtures :users, :email_addresses, :roles

  def test_categories_are_parsed_one_per_line_with_fallback_colours
    Setting.plugin_redmine_gcal_events = RedmineGcalEvents::DEFAULTS.merge('categories' => "Meeting | #112233\nFair\n\nDeadline | nope")
    cats = RedmineGcalEvents::Config.categories
    assert_equal %w[Meeting Fair Deadline], cats.map { |c| c[:name] }
    assert_equal '#112233', cats[0][:color]
    assert_equal RedmineGcalEvents::CATEGORY_PALETTE[1], cats[1][:color]
    assert_equal RedmineGcalEvents::CATEGORY_PALETTE[2], cats[2][:color]
  ensure
    Setting.plugin_redmine_gcal_events = RedmineGcalEvents::DEFAULTS
  end

  def test_service_account_key_is_stored_encrypted_and_round_trips
    blob = RedmineGcalEvents::Crypto.encrypt('client_email' => 'x@y.example', 'private_key' => 'secret')
    refute_includes blob, 'secret'
    assert_equal 'secret', RedmineGcalEvents::Crypto.decrypt(blob)['private_key']
    assert_nil RedmineGcalEvents::Crypto.decrypt('garbage')
  end

  def test_event_needs_title_and_a_valid_range
    ev = RedmineGcalEvent.new(starts_at: Time.utc(2026, 5, 1, 10), ends_at: Time.utc(2026, 5, 1, 9))
    refute ev.valid?
    ev.title = 'Kick-off'
    refute ev.valid?, 'end before start is rejected'
    ev.ends_at = Time.utc(2026, 5, 1, 11)
    assert ev.valid?
  end

  def test_all_day_events_use_an_exclusive_end
    ev = RedmineGcalEvent.new(title: 'Fair', all_day: true, starts_at: Time.utc(2026, 5, 4), ends_at: Time.utc(2026, 5, 7))
    tz = ActiveSupport::TimeZone['UTC']
    assert_equal Date.new(2026, 5, 4), ev.local_start_date(tz)
    assert_equal Date.new(2026, 5, 6), ev.local_end_date(tz)
    json = ev.as_api(tz)
    assert_equal '2026-05-04', json[:start_date]
    assert_equal '2026-05-06', json[:end_date]
  end

  def test_between_finds_overlapping_events_only
    inside = RedmineGcalEvent.create!(title: 'in', starts_at: Time.utc(2026, 5, 10, 9), ends_at: Time.utc(2026, 5, 10, 10))
    RedmineGcalEvent.create!(title: 'out', starts_at: Time.utc(2026, 6, 10, 9), ends_at: Time.utc(2026, 6, 10, 10))
    found = RedmineGcalEvent.between(Time.utc(2026, 5, 1), Time.utc(2026, 5, 31))
    assert_equal [inside.id], found.map(&:id)
  end

  def test_deleting_an_event_that_never_reached_google_removes_it
    ev = RedmineGcalEvent.create!(title: 'tmp', starts_at: Time.utc(2026, 5, 10, 9), ends_at: Time.utc(2026, 5, 10, 10))
    ev.soft_delete!
    assert_nil RedmineGcalEvent.unscoped.find_by(id: ev.id)
  end

  def test_deleting_a_synced_event_only_marks_it
    ev = RedmineGcalEvent.create!(title: 'synced', google_event_id: 'g1', starts_at: Time.utc(2026, 5, 10, 9), ends_at: Time.utc(2026, 5, 10, 10))
    ev.soft_delete!
    assert_nil RedmineGcalEvent.find_by(id: ev.id)
    assert RedmineGcalEvent.unscoped.find(ev.id).deleted_at
  end

  def test_access_rules
    assert RedmineGcalEvents::Access.can_view?(User.find(1))
    assert RedmineGcalEvents::Access.can_manage?(User.find(1))
    refute RedmineGcalEvents::Access.can_view?(User.anonymous)
    refute RedmineGcalEvents::Access.can_manage?(User.find(2))
  end

  def test_modern_ui_style_integration_contract_is_met
    %i[can_view? can_manage?].each { |m| assert RedmineGcalEvents::Access.respond_to?(m) }
    %i[gcal_ready? categories tracker_ids time_zone flag?].each { |m| assert RedmineGcalEvents::Config.respond_to?(m) }
    %i[run_async run_soon].each { |m| assert RedmineGcalEvents::Syncer.respond_to?(m) }
    assert RedmineGcalEvent.respond_to?(:between)
  end
end
