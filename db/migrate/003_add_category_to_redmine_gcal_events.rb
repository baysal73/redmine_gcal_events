# frozen_string_literal: true

class AddCategoryToRedmineGcalEvents < ActiveRecord::Migration[7.2]
  def change
    add_column :redmine_gcal_events, :category, :string
    add_index :redmine_gcal_events, :contact_id
  end
end
