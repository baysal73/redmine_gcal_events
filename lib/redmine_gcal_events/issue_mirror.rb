# frozen_string_literal: true

module RedmineGcalEvents
  # Which issues are mirrored as events and what they look like in Google.
  module IssueMirror
    module_function

    def scope(tracker_ids, include_closed: false)
      ids = Array(tracker_ids).map(&:to_i)
      return Issue.none if ids.empty?
      s = Issue.joins(:project).where(projects: { status: Project::STATUS_ACTIVE })
               .where(is_private: false, tracker_id: ids)
               .where('issues.start_date IS NOT NULL OR issues.due_date IS NOT NULL')
      s = s.joins(:status).where(issue_statuses: { is_closed: false }) unless include_closed
      s.includes(:project, :tracker, :status, :assigned_to)
    end

    def url(issue)
      root = Redmine::Utils.relative_url_root.to_s
      "#{Setting.protocol}://#{Setting.host_name}#{root}/issues/#{issue.id}"
    end

    def body(issue)
      first = issue.start_date || issue.due_date
      last = issue.due_date || issue.start_date
      last = first if last < first
      desc = ["#{issue.tracker.name} ##{issue.id} – #{issue.status.name}",
              "Projekt: #{issue.project.name}",
              (issue.assigned_to ? "Zugewiesen: #{issue.assigned_to.name}" : nil),
              url(issue)].compact.join("\n")
      {
        'summary' => "##{issue.id} #{issue.subject}",
        'description' => desc,
        'start' => { 'date' => first.iso8601 },
        'end' => { 'date' => (last + 1).iso8601 },
        'transparency' => 'transparent',
        'extendedProperties' => { 'private' => { 'gcal_issue' => issue.id.to_s } }
      }
    end
  end
end
