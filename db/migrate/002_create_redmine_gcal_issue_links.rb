# frozen_string_literal: true

class CreateRedmineGcalIssueLinks < ActiveRecord::Migration[7.2]
  def change
    create_table :redmine_gcal_issue_links do |t|
      t.integer :issue_id, null: false
      t.string  :google_event_id, null: false
      t.string  :google_etag
      t.string  :digest
      t.datetime :created_on
    end
    add_index :redmine_gcal_issue_links, :issue_id, unique: true
    add_index :redmine_gcal_issue_links, :google_event_id
  end
end
