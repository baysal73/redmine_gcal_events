# frozen_string_literal: true

get 'gcal_events/contacts_search', to: 'redmine_gcal_events#contacts_search', as: :redmine_gcal_events_contacts_search
post 'gcal_events/move', to: 'redmine_gcal_events#move', as: :redmine_gcal_events_move
post 'gcal_events/sync_now', to: 'redmine_gcal_events#sync_now', as: :redmine_gcal_events_sync_now
post 'gcal_events/test_connection', to: 'redmine_gcal_events#test_connection', as: :redmine_gcal_events_test_connection
resources :redmine_gcal_events, path: 'gcal_events'
