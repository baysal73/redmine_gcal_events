# frozen_string_literal: true

require_relative '../../lib/redmine_gcal_events/syncer'

class RedmineGcalEventsController < ApplicationController
  menu_item :redmine_gcal_events
  helper :redmine_gcal_events

  VIEWS = %w[month week day list].freeze

  before_action :find_project_optional
  before_action :check_view_access, only: %i[index show]
  before_action :check_manage_access, only: %i[new create edit update destroy move contacts_search]
  before_action :require_admin, only: %i[sync_now test_connection]
  before_action :find_event, only: %i[show edit update destroy]
  accept_api_auth :index, :show, :create, :update, :destroy, :move

  def index
    tz = event_tz
    @tz = tz
    @view = VIEWS.include?(params[:view]) ? params[:view] : 'month'
    today = Time.now.in_time_zone(tz).to_date
    @today = today
    week_start = (Setting.start_of_week.presence || 1).to_i
    @week_start = week_start
    @q = params[:q].to_s.strip
    @category = params[:category].to_s.presence
    @mine = params[:mine] == '1'
    @anchor = (Date.parse(params[:date].to_s) rescue today)

    case @view
    when 'list'
      wide = @q.present? && params[:from].blank?
      from = params[:from].present? ? (Date.parse(params[:from]) rescue today) : (wide ? today - 730 : today)
      to = params[:to].present? ? (Date.parse(params[:to]) rescue from + 90) : (wide ? today + 730 : from + 90)
    when 'week'
      from = @anchor - ((@anchor.wday - week_start) % 7)
      to = from + 6
    when 'day'
      from = to = @anchor
    else
      @month = (Date.strptime(params[:month].to_s, '%Y-%m') rescue @anchor).beginning_of_month
      from = @month - ((@month.wday - week_start) % 7)
      last = @month.end_of_month
      to = last + ((week_start + 6 - last.wday) % 7)
    end
    @from = from
    @to = to
    @events = load_events(from, to, tz)
    @issues = load_issues(from, to)
    @can_manage = RedmineGcalEvents::Access.can_manage?(User.current, @project)
    RedmineGcalEvents::Syncer.maybe_run_async

    respond_to do |format|
      format.html do
        @days = Hash.new { |h, k| h[k] = [] }
        @events.each do |ev|
          (ev.local_start_date(tz)..ev.local_end_date(tz)).each { |d| @days[d] << [:event, ev] if d >= from && d <= to }
        end
        @issues.each do |is|
          first = is.start_date || is.due_date
          last = [is.due_date || is.start_date, first].max
          (first..last).each { |d| @days[d] << [:issue, is] if d >= from && d <= to }
        end
      end
      format.json do
        render json: {
          events: @events.map { |e| e.as_api(tz) },
          issues: @issues.map { |i| issue_api(i) },
          total_count: @events.size + @issues.size
        }
      end
    end
  end

  def show
    respond_to do |format|
      format.html
      format.json { render json: { event: @event.as_api(event_tz) } }
    end
  end

  def new
    tz = event_tz
    start = Time.now.in_time_zone(tz).change(min: 0) + 1.hour
    if (dm = params[:date].to_s.match(/\A(\d{4})-(\d{1,2})-(\d{1,2})\z/))
      tm = params[:time].to_s.match(/\A(\d{1,2}):(\d{2})\z/)
      h, m = tm ? [tm[1].to_i, tm[2].to_i] : [9, 0]
      start = tz.local(dm[1].to_i, dm[2].to_i, dm[3].to_i, h.clamp(0, 23), m.clamp(0, 59))
    end
    @event = RedmineGcalEvent.new(starts_at: start.utc, ends_at: (start + 1.hour).utc, project_id: @project&.id,
                           contact_id: params[:contact_id].presence)
  end

  def create
    @event = RedmineGcalEvent.new
    @event.author = User.current
    @event.project_id = @project.id if @project
    if save_from_params
      RedmineGcalEvents::Syncer.run_soon
      respond_to do |format|
        format.html { flash[:notice] = l(:notice_successful_create); redirect_to redmine_gcal_event_path(@event) }
        format.json { render json: { event: @event.as_api(event_tz) }, status: :created }
      end
    else
      respond_to do |format|
        format.html { render :new }
        format.json { render json: { errors: @event.errors.full_messages }, status: :unprocessable_entity }
      end
    end
  end

  def edit; end

  def update
    if save_from_params
      RedmineGcalEvents::Syncer.run_soon
      respond_to do |format|
        format.html { flash[:notice] = l(:notice_successful_update); redirect_to redmine_gcal_event_path(@event) }
        format.json { render json: { event: @event.as_api(event_tz) } }
      end
    else
      respond_to do |format|
        format.html { render :edit }
        format.json { render json: { errors: @event.errors.full_messages }, status: :unprocessable_entity }
      end
    end
  end

  def destroy
    @event.soft_delete!
    RedmineGcalEvents::Syncer.run_soon
    respond_to do |format|
      format.html { flash[:notice] = l(:notice_successful_delete); redirect_to redmine_gcal_events_path }
      format.json { head :no_content }
    end
  end

  # Drag and drop: moves (delta days, delta_minutes) or lengthens/shortens (resize_minutes) an event
  # or moves an issue by whole days.
  def move
    delta = params[:delta].to_i
    minutes = params[:delta_minutes].to_i
    resize = params[:resize_minutes].to_i
    if delta.zero? && minutes.zero? && resize.zero? || delta.abs > 3660 || minutes.abs > 7 * 24 * 60 || resize.abs > 7 * 24 * 60
      return render(json: { error: 'delta' }, status: :unprocessable_entity)
    end

    if params[:type] == 'issue'
      move_issue(delta)
    else
      move_event(delta, minutes, resize)
    end
  end

  # Contact search for the form (only when the CRM plugin is installed)
  def contacts_search
    return render(json: []) unless defined?(::Contact)
    q = params[:q].to_s.strip
    return render(json: []) if q.length < 2
    list = ::Contact.visible.live_search(q).order(:is_company, :first_name).limit(12).to_a
    render json: list.map { |c| { id: c.id, name: c.name, company: (c.is_company ? nil : c.company), type: (c.is_company ? 'company' : 'person') } }
  end

  def sync_now
    RedmineGcalEvents::Syncer.run_async
    flash[:notice] = l(:label_gcal_gcal_sync_started)
    redirect_to plugin_settings_path(Redmine::Plugin.find(:redmine_gcal_events))
  end

  def test_connection
    unless RedmineGcalEvents::Config.credentials.present? && RedmineGcalEvents::Config[:gcal_calendar_id].present?
      flash[:error] = l(:label_gcal_gcal_missing_config)
      return redirect_to(plugin_settings_path(Redmine::Plugin.find(:redmine_gcal_events)))
    end
    info = RedmineGcalEvents::GoogleSync.from_config(mode: :readonly, logger: ->(_m) {}).check
    flash[:notice] = "#{l(:label_gcal_gcal_connection_ok)}: #{info[:name]} (#{info[:time_zone]})"
  rescue StandardError => e
    flash[:error] = "#{l(:label_gcal_gcal_connection_failed)}: #{e.message[0, 300]}"
  ensure
    redirect_to plugin_settings_path(Redmine::Plugin.find(:redmine_gcal_events)) unless performed?
  end

  private

  def event_tz
    User.current.time_zone || ActiveSupport::TimeZone[RedmineGcalEvents::Config.time_zone] || ActiveSupport::TimeZone['Europe/Berlin']
  end

  def find_project_optional
    @project = Project.find(params[:project_id]) if params[:project_id].present?
  rescue ActiveRecord::RecordNotFound
    render_404
  end

  def check_view_access
    return require_login unless User.current.logged?
    deny_access unless RedmineGcalEvents::Access.can_view?(User.current, @project)
  end

  def check_manage_access
    return require_login unless User.current.logged?
    deny_access unless RedmineGcalEvents::Access.can_manage?(User.current, @project)
  end

  def find_event
    @event = RedmineGcalEvent.find(params[:id])
  rescue ActiveRecord::RecordNotFound
    render_404
  end

  def like(term)
    "%#{ActiveRecord::Base.sanitize_sql_like(term.downcase)}%"
  end

  def load_events(from, to, tz)
    scope = RedmineGcalEvent.between(tz.local(from.year, from.month, from.day).utc, tz.local(to.year, to.month, to.day).utc + 1.day)
    scope = scope.where(project_id: @project.self_and_descendants.pluck(:id)) if @project
    scope = scope.where(category: @category) if @category
    scope = scope.where(author_id: User.current.id) if @mine
    if @q.present?
      t = like(@q)
      scope = scope.where('LOWER(redmine_gcal_events.title) LIKE ? OR LOWER(redmine_gcal_events.location) LIKE ? OR LOWER(redmine_gcal_events.description) LIKE ?', t, t, t)
    end
    scope.includes(:project).order(:starts_at).to_a
  end

  def load_issues(from, to)
    ids = RedmineGcalEvents::Config.tracker_ids
    return [] if ids.empty? || @category
    scope = Issue.visible(User.current).where(tracker_id: ids)
                 .where('(issues.start_date IS NOT NULL AND issues.start_date <= ? AND COALESCE(issues.due_date, issues.start_date) >= ?) OR ' \
                        '(issues.start_date IS NULL AND issues.due_date BETWEEN ? AND ?)', to, from, from, to)
    scope = scope.joins(:status).where(issue_statuses: { is_closed: false }) unless RedmineGcalEvents::Config.flag?(:issue_include_closed)
    scope = scope.where(project_id: @project.self_and_descendants.pluck(:id)) if @project
    scope = scope.where(assigned_to_id: User.current.id) if @mine
    scope = scope.where('LOWER(issues.subject) LIKE ?', like(@q)) if @q.present?
    scope.includes(:project, :tracker, :status, :assigned_to).order(:id).limit(1000).to_a
  end

  def issue_api(issue)
    {
      id: issue.id, subject: issue.subject, tracker: issue.tracker.name, status: issue.status.name,
      project_id: issue.project_id, project: issue.project.name,
      start_date: issue.start_date&.iso8601, due_date: issue.due_date&.iso8601,
      assigned_to: issue.assigned_to&.name
    }
  end

  def move_issue(delta)
    return render(json: { error: 'delta' }, status: :unprocessable_entity) if delta.zero?
    issue = Issue.visible.find_by(id: params[:id])
    return render(json: { error: 'not found' }, status: :not_found) unless issue
    return render(json: { error: l(:label_gcal_move_forbidden) }, status: :forbidden) unless issue.editable?(User.current)

    attrs = {}
    attrs['start_date'] = (issue.start_date + delta).iso8601 if issue.start_date
    attrs['due_date'] = (issue.due_date + delta).iso8601 if issue.due_date
    unless attrs.keys.all? { |k| issue.safe_attribute?(k) }
      return render(json: { error: l(:label_gcal_move_dates_locked) }, status: :forbidden)
    end
    issue.init_journal(User.current)
    issue.safe_attributes = attrs
    if issue.save
      RedmineGcalEvents::Syncer.run_soon
      render json: { ok: true }
    else
      render json: { error: issue.errors.full_messages.join(', ') }, status: :unprocessable_entity
    end
  end

  def move_event(delta, minutes, resize)
    ev = RedmineGcalEvent.find_by(id: params[:id])
    return render(json: { error: 'not found' }, status: :not_found) unless ev
    tz = event_tz
    if ev.all_day
      return render(json: { error: 'delta' }, status: :unprocessable_entity) if delta.zero?
      ev.starts_at += delta.days
      ev.ends_at += delta.days
    elsif resize != 0
      ev.ends_at = ev.ends_at + resize.minutes
    else
      ev.starts_at = (ev.starts_at.in_time_zone(tz) + delta.days + minutes.minutes).utc
      ev.ends_at = (ev.ends_at.in_time_zone(tz) + delta.days + minutes.minutes).utc
    end
    if ev.save
      RedmineGcalEvents::Syncer.run_soon
      render json: { ok: true }
    else
      render json: { error: ev.errors.full_messages.join(', ') }, status: :unprocessable_entity
    end
  end

  # Accepts form fields (event[...]) and flat JSON.
  def save_from_params
    p = (params[:event].presence || params).to_unsafe_h.with_indifferent_access
    tz = event_tz
    @event.title = p[:title] if p.key?(:title)
    @event.description = p[:description] if p.key?(:description)
    @event.location = p[:location] if p.key?(:location)
    @event.category = p[:category].presence if p.key?(:category)
    @event.project_id = p[:project_id].presence if p.key?(:project_id) && @project.nil?
    if p.key?(:contact_id)
      cid = p[:contact_id].presence
      if cid && defined?(::Contact) && !::Contact.visible.exists?(id: cid)
        @event.errors.add(:base, l(:label_gcal_contact_invalid))
        return false
      end
      @event.contact_id = cid
    end
    @event.all_day = ActiveModel::Type::Boolean.new.cast(p[:all_day]) if p.key?(:all_day)

    begin
      if @event.all_day
        sd = p[:start_date].presence || p[:starts_at].presence
        ed = p[:end_date].presence || p[:ends_at].presence
        if sd
          s = Date.parse(sd.to_s[0, 10])
          e = ed ? Date.parse(ed.to_s[0, 10]) : s
          e = s if e < s
          @event.starts_at = Time.utc(s.year, s.month, s.day)
          @event.ends_at = Time.utc(e.year, e.month, e.day) + 1.day
        end
      else
        @event.starts_at = tz.parse(p[:starts_at].to_s).utc if p[:starts_at].present?
        @event.ends_at = tz.parse(p[:ends_at].to_s).utc if p[:ends_at].present?
      end
    rescue ArgumentError
      @event.errors.add(:base, l(:label_redmine_gcal_event_invalid_time))
      return false
    end
    @event.save
  end
end
