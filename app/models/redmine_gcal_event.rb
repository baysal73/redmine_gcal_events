# frozen_string_literal: true

class RedmineGcalEvent < ApplicationRecord
  self.table_name = 'redmine_gcal_events'

  belongs_to :author, class_name: 'User', optional: true
  belongs_to :project, optional: true

  default_scope { where(deleted_at: nil) }
  scope :between, ->(from, to) { where('redmine_gcal_events.starts_at < ? AND redmine_gcal_events.ends_at > ?', to, from) }

  attr_accessor :from_sync

  validates :title, presence: true, length: { maximum: 255 }
  validates :starts_at, :ends_at, presence: true
  validate :end_after_start

  before_save { self.needs_push = true unless from_sync }

  # All-day events are stored the way Google does: start 00:00 UTC, end exclusive.
  def local_start_date(tz)
    all_day ? starts_at.utc.to_date : starts_at.in_time_zone(tz).to_date
  end

  def local_end_date(tz)
    last = all_day ? ends_at.utc.to_date - 1 : (ends_at.in_time_zone(tz) - 1.second).to_date
    [last, local_start_date(tz)].max
  end

  # Deleting only marks the event first, so the sync can pass the deletion on to Google.
  def soft_delete!
    if google_event_id.blank?
      self.class.unscoped.where(id: id).delete_all
    else
      self.class.unscoped.where(id: id).update_all(deleted_at: Time.now.utc, needs_push: true, updated_on: Time.now.utc)
    end
  end

  def as_api(tz)
    h = {
      id: id, title: title, description: description, location: location, all_day: all_day,
      project_id: project_id, contact_id: contact_id, author_id: author_id, category: category,
      updated_on: updated_on&.utc&.iso8601
    }
    if all_day
      h[:start_date] = local_start_date(tz).iso8601
      h[:end_date] = local_end_date(tz).iso8601
    else
      h[:starts_at] = starts_at.in_time_zone(tz).iso8601
      h[:ends_at] = ends_at.in_time_zone(tz).iso8601
    end
    h
  end

  def contact
    return nil unless contact_id && defined?(::Contact)
    @contact ||= ::Contact.find_by(id: contact_id)
  end

  def color
    RedmineGcalEvents::Config.category_color(category)
  end

  private

  def end_after_start
    return unless starts_at && ends_at
    errors.add(:ends_at, :greater_than_start_date) if ends_at <= starts_at
  end
end
