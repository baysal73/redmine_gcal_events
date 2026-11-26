# frozen_string_literal: true

namespace :redmine_gcal_events do
  desc 'Syncs events/issues with Google Calendar (settings from the plugin configuration). MODE=readonly|readwrite'
  task sync: :environment do
    require_relative '../redmine_gcal_events/syncer'
    mode = (ENV['MODE'].presence || 'readwrite').to_sym
    abort 'MODE must be readonly or readwrite' unless %i[readonly readwrite].include?(mode)
    res = RedmineGcalEvents::Syncer.run!(mode: mode)
    puts res.to_json
    exit(res['ok'] ? 0 : 1)
  end

  desc 'Reads a service account key (JSON file) into the plugin settings. FILE=/path/key.json'
  task import_credentials: :environment do
    file = ENV['FILE'].presence or abort 'FILE is missing'
    data = JSON.parse(File.read(file))
    abort 'Not a valid service account file' unless data['client_email'].present? && data['private_key'].present? && data['token_uri'].present?
    s = RedmineGcalEvents::Config.all.dup
    s['gcal_credentials_enc'] = RedmineGcalEvents::Crypto.encrypt(data)
    Setting.plugin_redmine_gcal_events = s
    puts "Saved for #{data['client_email']}"
  end
end
