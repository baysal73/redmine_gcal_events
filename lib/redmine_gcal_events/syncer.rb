# frozen_string_literal: true

require_relative 'google_sync'
require_relative 'issue_mirror'

module RedmineGcalEvents
  # Controls lock, schedule and status of the sync. Runs in Redmine's background thread
  # (no cron job needed), but it can also be started with the rake task.
  module Syncer
    LOCK_TTL = 10 * 60
    @mutex = Mutex.new
    @scheduled = false

    module_function

    def status
      raw = RedmineGcalEventSyncState.get('last_run')
      raw ? JSON.parse(raw) : nil
    rescue StandardError
      nil
    end

    # Runs the sync now (blocking). Returns a status hash.
    def run!(mode: :readwrite)
      return { 'ok' => false, 'message' => 'The sync is not enabled or not fully configured' } unless Config.gcal_ready?
      return { 'ok' => false, 'message' => 'A sync is already running' } unless acquire_lock

      log = []
      result = { 'started_at' => Time.now.utc.iso8601 }
      begin
        stats = GoogleSync.from_config(mode: mode, logger: ->(m) { log << m }).run
        result.merge!('ok' => stats[:errors].to_i.zero?, 'stats' => stats.transform_keys(&:to_s), 'log' => log.last(20))
      rescue StandardError => e
        result.merge!('ok' => false, 'message' => e.message[0, 400], 'log' => log.last(20))
      ensure
        result['finished_at'] = Time.now.utc.iso8601
        RedmineGcalEventSyncState.set('last_run', result.to_json)
        release_lock
      end
      result
    end

    # Starts a sync in the background when the last one is older than the interval.
    def maybe_run_async
      return unless Config.gcal_ready?
      last = status
      if last && last['finished_at']
        return if Time.iso8601(last['finished_at']) > Time.now.utc - Config.interval_minutes * 60
      end
      run_async
    end

    # After a change (e.g. moving an event): wait briefly, then sync.
    def run_soon
      return unless Config.gcal_ready?
      @mutex.synchronize do
        return if @scheduled
        @scheduled = true
      end
      Thread.new do
        sleep 4
        @mutex.synchronize { @scheduled = false }
        wrap { run! }
      rescue StandardError => e
        Rails.logger.error("[redmine_gcal_events] run_soon: #{e.message}")
      end
    end

    def run_async
      Thread.new do
        wrap { run! }
      rescue StandardError => e
        Rails.logger.error("[redmine_gcal_events] run_async: #{e.message}")
      end
    end

    def wrap(&block)
      Rails.application.executor.wrap(&block)
    end

    def acquire_lock
      acquired = false
      RedmineGcalEventSyncState.transaction do
        rec = RedmineGcalEventSyncState.lock.find_or_create_by(name: 'lock')
        if rec.value.blank? || Time.iso8601(rec.value) < Time.now.utc - LOCK_TTL
          rec.update!(value: Time.now.utc.iso8601)
          acquired = true
        end
      end
      acquired
    rescue ActiveRecord::RecordNotUnique
      false
    end

    def release_lock
      RedmineGcalEventSyncState.where(name: 'lock').update_all(value: nil)
    end
  end
end
