# frozen_string_literal: true

class CreateRedmineGcalEvents < ActiveRecord::Migration[7.2]
  def change
    create_table :redmine_gcal_events do |t|
      t.string   :title, null: false
      t.text     :description
      t.string   :location
      t.boolean  :all_day, null: false, default: false
      t.datetime :starts_at, null: false
      t.datetime :ends_at, null: false
      t.integer  :project_id
      t.integer  :contact_id
      t.integer  :author_id
      t.string   :google_event_id
      t.string   :google_etag
      t.boolean  :needs_push, null: false, default: true
      t.datetime :deleted_at
      t.datetime :created_on
      t.datetime :updated_on
    end
    add_index :redmine_gcal_events, :starts_at
    add_index :redmine_gcal_events, :google_event_id, unique: true
    add_index :redmine_gcal_events, :needs_push

    create_table :redmine_gcal_event_sync_states do |t|
      t.string :name, null: false
      t.text   :value
    end
    add_index :redmine_gcal_event_sync_states, :name, unique: true
  end
end
