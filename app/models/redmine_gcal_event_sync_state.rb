# frozen_string_literal: true

class RedmineGcalEventSyncState < ApplicationRecord
  self.table_name = 'redmine_gcal_event_sync_states'

  def self.get(name)
    find_by(name: name)&.value
  end

  def self.set(name, value)
    rec = find_or_initialize_by(name: name)
    rec.value = value
    rec.save!
  end

  def self.clear(name)
    where(name: name).delete_all
  end
end
