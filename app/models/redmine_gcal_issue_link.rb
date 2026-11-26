# frozen_string_literal: true

# Remembers which Google event belongs to which Redmine issue.
class RedmineGcalIssueLink < ApplicationRecord
  self.table_name = 'redmine_gcal_issue_links'
end
