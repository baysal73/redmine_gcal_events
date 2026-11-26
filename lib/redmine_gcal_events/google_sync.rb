# frozen_string_literal: true

require 'openssl'
require 'base64'
require 'json'
require 'net/http'
require 'uri'
require 'digest'

module RedmineGcalEvents
  # Sync between Redmine (events + issues) and a Google calendar through a service account.
  # Events: both directions. Issues: Redmine -> Google only (a mirror, meant to be read-only in Google).
  class GoogleSync
    API = 'https://www.googleapis.com/calendar/v3'
    SCOPE = 'https://www.googleapis.com/auth/calendar'
    PAST_DAYS = 365
    FUTURE_DAYS = 730
    MAX_WRITES_PER_RUN = 200

    class ApiError < StandardError
      attr_reader :status
      def initialize(status, body)
        @status = status
        super("Google API #{status}: #{body.to_s[0, 300]}")
      end
    end

    attr_reader :stats

    def initialize(credentials:, calendar_id:, time_zone: 'Europe/Berlin', mode: :readwrite,
                   issue_tracker_ids: [], include_closed: false, logger: nil)
      @key = credentials
      @calendar_id = calendar_id
      @time_zone = time_zone
      @mode = mode.to_sym
      @tracker_ids = Array(issue_tracker_ids)
      @include_closed = include_closed
      @log = logger || ->(m) { puts m }
      @stats = Hash.new(0)
      @writes = 0
    end

    def self.from_config(mode: :readwrite, logger: nil)
      new(credentials: Config.credentials, calendar_id: Config[:gcal_calendar_id], time_zone: Config.time_zone,
          mode: mode, issue_tracker_ids: Config.tracker_ids, include_closed: Config.flag?(:issue_include_closed), logger: logger)
    end

    def run
      pull
      if @mode == :readwrite
        push
        sync_issues
      end
      @log.call("Sync finished (#{@mode}): #{@stats.map { |k, v| "#{k}=#{v}" }.join(' ')}")
      @stats
    end

    # Connection test without changes: returns calendar name and access role.
    def check
      cal_info = api(:get, "/calendars/#{cal}")
      { name: cal_info['summary'], time_zone: cal_info['timeZone'] }
    end

    private

    # ---------- Google -> Redmine ----------
    def pull
      started = Time.now.utc
      since = RedmineGcalEventSyncState.get('last_pull_at')
      params = {
        'singleEvents' => 'true', 'showDeleted' => 'true', 'maxResults' => '250',
        'timeMin' => (started - PAST_DAYS * 86_400).iso8601,
        'timeMax' => (started + FUTURE_DAYS * 86_400).iso8601
      }
      params['updatedMin'] = (Time.iso8601(since) - 600).iso8601 if since.present?
      page = nil
      loop do
        params['pageToken'] = page if page
        res = api(:get, "/calendars/#{cal}/events", query: params)
        (res['items'] || []).each { |item| import_item(item) }
        page = res['nextPageToken']
        break unless page
      end
      RedmineGcalEventSyncState.set('last_pull_at', started.iso8601)
    end

    def import_item(item)
      marker = item.dig('extendedProperties', 'private', 'gcal_issue')
      if marker.present?
        # Issue mirrored by us: do not import it as an event. If it was changed/deleted in Google, send it again.
        link = RedmineGcalIssueLink.find_by(google_event_id: item['id'])
        if link && (item['status'] == 'cancelled' || link.google_etag != item['etag'])
          item['status'] == 'cancelled' ? link.delete : link.update_columns(digest: nil)
        end
        return
      end

      ev = RedmineGcalEvent.unscoped.find_by(google_event_id: item['id'])
      if item['status'] == 'cancelled'
        RedmineGcalIssueLink.where(google_event_id: item['id']).delete_all
        if ev
          ev.delete
          @stats[:deleted_local] += 1
        end
        return
      end
      return if ev && ev.google_etag == item['etag']
      return if ev&.deleted_at
      start_h = item['start'] || {}
      end_h = item['end'] || {}
      return if start_h.empty?
      google_updated = item['updated'] ? Time.iso8601(item['updated']) : nil
      return if ev && ev.needs_push && google_updated && ev.updated_on && ev.updated_on > google_updated

      ev ||= RedmineGcalEvent.new(google_event_id: item['id'])
      ev.from_sync = true
      ev.title = item['summary'].presence || '(ohne Titel)'
      ev.description = item['description']
      ev.location = item['location']
      cat = item.dig('extendedProperties', 'private', 'gcal_category')
      ev.category = cat.presence if item.dig('extendedProperties', 'private')&.key?('gcal_category')
      if start_h['date']
        s = Date.parse(start_h['date'])
        e = Date.parse(end_h['date'] || start_h['date'])
        e = s + 1 if e <= s
        ev.all_day = true
        ev.starts_at = Time.utc(s.year, s.month, s.day)
        ev.ends_at = Time.utc(e.year, e.month, e.day)
      else
        ev.all_day = false
        ev.starts_at = Time.iso8601(start_h['dateTime']).utc
        ev.ends_at = Time.iso8601((end_h['dateTime'] || start_h['dateTime'])).utc
        ev.ends_at = ev.starts_at + 1.hour if ev.ends_at <= ev.starts_at
      end
      ev.google_etag = item['etag']
      ev.needs_push = false
      new_rec = ev.new_record?
      ev.save!
      @stats[new_rec ? :created_local : :updated_local] += 1
    rescue StandardError => e
      @stats[:errors] += 1
      @log.call("Error importing #{item['id']}: #{e.message}")
    end

    # ---------- Redmine -> Google (events) ----------
    def push
      RedmineGcalEvent.unscoped.where(needs_push: true).find_each do |ev|
        break if @writes >= MAX_WRITES_PER_RUN
        push_one(ev)
      rescue StandardError => e
        @stats[:errors] += 1
        @log.call("Error sending event ##{ev.id}: #{e.message}")
      end
    end

    def push_one(ev)
      if ev.deleted_at
        if ev.google_event_id.present?
          delete_remote(ev.google_event_id)
          @stats[:deleted_remote] += 1
        end
        RedmineGcalEvent.unscoped.where(id: ev.id).delete_all
        return
      end

      body = event_body(ev)
      res =
        if ev.google_event_id.present?
          @stats[:updated_remote] += 1
          write(:patch, "/calendars/#{cal}/events/#{ev.google_event_id}", body)
        else
          @stats[:created_remote] += 1
          write(:post, "/calendars/#{cal}/events", body)
        end
      RedmineGcalEvent.unscoped.where(id: ev.id).update_all(google_event_id: res['id'], google_etag: res['etag'], needs_push: false)
    end

    def event_body(ev)
      body = { 'summary' => ev.title, 'description' => ev.description.to_s, 'location' => ev.location.to_s }
      body['extendedProperties'] = { 'private' => { 'gcal_category' => ev.category.to_s } }
      if ev.all_day
        body['start'] = { 'date' => ev.starts_at.utc.to_date.iso8601 }
        body['end'] = { 'date' => ev.ends_at.utc.to_date.iso8601 }
      else
        body['start'] = { 'dateTime' => ev.starts_at.utc.iso8601, 'timeZone' => @time_zone }
        body['end'] = { 'dateTime' => ev.ends_at.utc.iso8601, 'timeZone' => @time_zone }
      end
      body
    end

    # ---------- Redmine -> Google (issues) ----------
    def sync_issues
      scope = RedmineGcalEvents::IssueMirror.scope(@tracker_ids, include_closed: @include_closed)
      wanted = {}
      scope.find_each { |issue| wanted[issue.id] = issue }

      RedmineGcalIssueLink.find_each do |link|
        break if @writes >= MAX_WRITES_PER_RUN
        next if wanted.key?(link.issue_id)
        begin
          delete_remote(link.google_event_id)
          @stats[:issues_removed] += 1
        rescue StandardError => e
          @stats[:errors] += 1
          @log.call("Error removing issue ##{link.issue_id}: #{e.message}")
          next
        end
        link.delete
      end

      links = RedmineGcalIssueLink.all.index_by(&:issue_id)
      wanted.each_value do |issue|
        break if @writes >= MAX_WRITES_PER_RUN
        body = RedmineGcalEvents::IssueMirror.body(issue)
        digest = Digest::SHA1.hexdigest(body.to_json)
        link = links[issue.id]
        next if link && link.digest == digest
        begin
          if link
            begin
              res = write(:patch, "/calendars/#{cal}/events/#{link.google_event_id}", body)
              @stats[:issues_updated] += 1
            rescue ApiError => e
              raise unless [404, 410].include?(e.status)
              res = write(:post, "/calendars/#{cal}/events", body)
              @stats[:issues_created] += 1
            end
            link.update_columns(google_event_id: res['id'], google_etag: res['etag'], digest: digest)
          else
            res = write(:post, "/calendars/#{cal}/events", body)
            RedmineGcalIssueLink.create!(issue_id: issue.id, google_event_id: res['id'], google_etag: res['etag'], digest: digest)
            @stats[:issues_created] += 1
          end
        rescue StandardError => e
          @stats[:errors] += 1
          @log.call("Error with issue ##{issue.id}: #{e.message}")
        end
      end
    end

    # ---------- HTTP / Auth ----------
    def cal
      URI.encode_www_form_component(@calendar_id)
    end

    def write(method, path, body)
      @writes += 1
      sleep 0.1
      api(method, path, body: body, query: { 'sendUpdates' => 'none' })
    end

    def delete_remote(event_id)
      @writes += 1
      api(:delete, "/calendars/#{cal}/events/#{event_id}", query: { 'sendUpdates' => 'none' })
    rescue ApiError => e
      raise unless [404, 410].include?(e.status)
    end

    def access_token
      return @token if @token && @token_expires > Time.now + 60
      now = Time.now.to_i
      b64 = ->(s) { Base64.urlsafe_encode64(s, padding: false) }
      header = b64.call({ alg: 'RS256', typ: 'JWT' }.to_json)
      claims = b64.call({ iss: @key['client_email'], scope: SCOPE, aud: @key['token_uri'], iat: now, exp: now + 3600 }.to_json)
      sig = OpenSSL::PKey::RSA.new(@key['private_key']).sign('SHA256', "#{header}.#{claims}")
      res = Net::HTTP.post_form(URI(@key['token_uri']), 'grant_type' => 'urn:ietf:params:oauth:grant-type:jwt-bearer',
                                                        'assertion' => "#{header}.#{claims}.#{b64.call(sig)}")
      raise ApiError.new(res.code.to_i, res.body) unless res.is_a?(Net::HTTPSuccess)
      data = JSON.parse(res.body)
      @token = data['access_token']
      @token_expires = Time.now + data['expires_in'].to_i
      @token
    end

    def api(method, path, query: nil, body: nil)
      uri = URI(API + path)
      uri.query = URI.encode_www_form(query) if query && !query.empty?
      klass = { get: Net::HTTP::Get, post: Net::HTTP::Post, patch: Net::HTTP::Patch, delete: Net::HTTP::Delete }.fetch(method)
      req = klass.new(uri)
      req['Authorization'] = "Bearer #{access_token}"
      if body
        req['Content-Type'] = 'application/json'
        req.body = body.to_json
      end
      res = Net::HTTP.start(uri.host, uri.port, use_ssl: true, read_timeout: 30, open_timeout: 15) { |h| h.request(req) }
      raise ApiError.new(res.code.to_i, res.body) unless res.is_a?(Net::HTTPSuccess)
      res.body.to_s.empty? ? {} : JSON.parse(res.body)
    end
  end
end
