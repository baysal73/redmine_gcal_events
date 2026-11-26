# frozen_string_literal: true

require 'json'

module RedmineGcalEvents
  DEFAULTS = {
    'gcal_enabled' => '0',
    'gcal_calendar_id' => '',
    'gcal_credentials_enc' => '',
    'gcal_time_zone' => 'Europe/Berlin',
    'sync_interval' => '5',
    'issue_tracker_ids' => [],
    'issue_include_closed' => '0',
    'disable_core_calendar' => '0',
    'access_mode' => 'permission', # permission | everyone
    'categories' => '',            # one per line: Name | #colour
    'week_start_hour' => '7',
    'week_end_hour' => '21'
  }.freeze

  CATEGORY_PALETTE = %w[#2d3a7a #0b7a75 #b3261e #7b3fa0 #2e7d32 #c2410c #1d4ed8 #8a6d00].freeze
  DEFAULT_COLOR = '#2d3a7a'
  ISSUE_COLOR = '#e8890c'

  module Config
    module_function

    def all
      stored = Setting.plugin_redmine_gcal_events
      DEFAULTS.merge(stored.is_a?(Hash) ? stored : {})
    rescue StandardError
      DEFAULTS.dup
    end

    def [](key)
      all[key.to_s]
    end

    def flag?(key)
      all[key.to_s].to_s == '1'
    end

    def tracker_ids
      Array(all['issue_tracker_ids']).reject(&:blank?).map(&:to_i)
    end

    def time_zone
      all['gcal_time_zone'].presence || 'Europe/Berlin'
    end

    def interval_minutes
      [all['sync_interval'].to_i, 1].max
    end

    def credentials
      Crypto.decrypt(all['gcal_credentials_enc'])
    end

    # [{name:, color:}] from the "categories" setting (one line per category: Name | #rrggbb)
    def categories
      all['categories'].to_s.lines.map(&:strip).reject(&:empty?).each_with_index.map do |line, i|
        name, color = line.split('|', 2).map { |x| x.to_s.strip }
        color = CATEGORY_PALETTE[i % CATEGORY_PALETTE.size] unless color =~ /\A#[0-9a-fA-F]{6}\z/
        { name: name, color: color }
      end
    end

    def category_color(name)
      return DEFAULT_COLOR if name.blank?
      categories.find { |c| c[:name] == name }&.dig(:color) || DEFAULT_COLOR
    end

    def hour_range
      a = all['week_start_hour'].to_i.clamp(0, 22)
      b = all['week_end_hour'].to_i.clamp(a + 1, 24)
      [a, b]
    end

    def gcal_ready?
      flag?(:gcal_enabled) && all['gcal_calendar_id'].present? && credentials.present?
    end

    def core_calendar_disabled?
      flag?(:disable_core_calendar)
    end
  end

  # Encrypts the service account key with Redmine's secret_key_base.
  module Crypto
    module_function

    def encryptor
      key = ActiveSupport::KeyGenerator.new(Rails.application.secret_key_base).generate_key('redmine_gcal_events/credentials', 32)
      ActiveSupport::MessageEncryptor.new(key)
    end

    def encrypt(hash)
      encryptor.encrypt_and_sign(hash.to_json)
    end

    def decrypt(blob)
      return nil if blob.blank?
      JSON.parse(encryptor.decrypt_and_verify(blob))
    rescue StandardError
      nil
    end
  end

  module Access
    module_function

    # Viewing: administrator, or (depending on the setting) every signed-in user, or a role with the permission.
    def can_view?(user, project = nil)
      return false if user.nil? || !user.logged?
      return true if user.admin?
      return true if Config[:access_mode] == 'everyone' && (project.nil? || project.module_enabled?(:redmine_gcal_events))
      project ? user.allowed_to?(:view_redmine_gcal_events, project) : user.allowed_to?(:view_redmine_gcal_events, nil, global: true)
    end

    def can_manage?(user, project = nil)
      return false if user.nil? || !user.logged?
      return true if user.admin?
      project ? user.allowed_to?(:manage_redmine_gcal_events, project) : user.allowed_to?(:manage_redmine_gcal_events, nil, global: true)
    end
  end
end
