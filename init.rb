# frozen_string_literal: true

require_relative 'lib/redmine_gcal_events'
require_relative 'lib/redmine_gcal_events/patches'

# never write the service account key to the log
Rails.application.config.filter_parameters |= %i[gcal_credentials_new gcal_credentials_enc private_key]

Redmine::Plugin.register :redmine_gcal_events do
  name 'Redmine GCal Events'
  author 'baysal73'
  description 'Shared event calendar with issues, drag and drop and two-way sync with Google Calendar (service account)'
  version '0.1.0'
  url 'https://github.com/baysal73/redmine_gcal_events'
  author_url 'https://github.com/baysal73'
  requires_redmine version_or_higher: '7.0.0'

  settings default: RedmineGcalEvents::DEFAULTS, partial: 'settings/redmine_gcal_events'

  project_module :redmine_gcal_events do
    permission :view_redmine_gcal_events, { redmine_gcal_events: %i[index show] }, read: true, global: true
    permission :manage_redmine_gcal_events, { redmine_gcal_events: %i[new create edit update destroy move] }, global: true
  end

  menu :top_menu, :redmine_gcal_events, { controller: 'redmine_gcal_events', action: 'index' },
       caption: :label_redmine_gcal_events,
       if: proc { RedmineGcalEvents::Access.can_view?(User.current) }
  menu :project_menu, :redmine_gcal_events, { controller: 'redmine_gcal_events', action: 'index' },
       caption: :label_redmine_gcal_events, param: :project_id
end

gcal_apply_patches = lambda { RedmineGcalEvents::Patches.apply! }
Rails.configuration.to_prepare(&gcal_apply_patches)
Rails.application.config.after_initialize { gcal_apply_patches.call }
