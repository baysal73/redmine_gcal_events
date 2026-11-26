# frozen_string_literal: true

module RedmineGcalEventsHelper
  def redmine_gcal_event_tz
    User.current.time_zone || ActiveSupport::TimeZone[RedmineGcalEvents::Config.time_zone] || ActiveSupport::TimeZone['Europe/Berlin']
  end

  def redmine_gcal_event_when(ev)
    tz = redmine_gcal_event_tz
    if ev.all_day
      s = ev.local_start_date(tz)
      e = ev.local_end_date(tz)
      s == e ? format_date(s) : "#{format_date(s)} – #{format_date(e)}"
    else
      s = ev.starts_at.in_time_zone(tz)
      e = ev.ends_at.in_time_zone(tz)
      if s.to_date == e.to_date
        "#{format_date(s.to_date)} #{s.strftime('%H:%M')} – #{e.strftime('%H:%M')}"
      else
        "#{format_date(s.to_date)} #{s.strftime('%H:%M')} – #{format_date(e.to_date)} #{e.strftime('%H:%M')}"
      end
    end
  end

  def redmine_gcal_event_input_value(time, tz)
    time&.in_time_zone(tz)&.strftime('%Y-%m-%dT%H:%M')
  end

  # Gemeinsame Query-Parameter, damit Filter beim Blaettern erhalten bleiben.
  def gcal_base_params
    {
      project_id: @project&.identifier, q: @q.presence, category: @category, mine: (@mine ? '1' : nil)
    }.compact
  end

  def gcal_chip_style(color)
    "--c:#{color}"
  end

  # Splits timed events into segments for one day (minutes since midnight).
  def gcal_segments(events, day, tz)
    day_start = tz.local(day.year, day.month, day.day)
    day_end = day_start + 1.day
    events.reject(&:all_day).filter_map do |ev|
      s = ev.starts_at.in_time_zone(tz)
      e = ev.ends_at.in_time_zone(tz)
      next unless s < day_end && e > day_start
      ss = [s, day_start].max
      ee = [e, day_end].min
      { ev: ev, s: ((ss - day_start) / 60).round, e: ((ee - day_start) / 60).round, whole: (s >= day_start && e <= day_end) }
    end
  end

  # Spreads overlapping segments over columns (:col, :cols).
  def gcal_assign_columns(segs)
    segs = segs.sort_by { |x| [x[:s], -x[:e]] }
    clusters = []
    current = []
    cluster_end = 0
    segs.each do |sg|
      if current.empty? || sg[:s] < cluster_end
        current << sg
        cluster_end = [cluster_end, sg[:e]].max
      else
        clusters << current
        current = [sg]
        cluster_end = sg[:e]
      end
    end
    clusters << current unless current.empty?
    clusters.each do |cl|
      cols = []
      cl.each do |sg|
        idx = cols.index { |last_end| last_end <= sg[:s] }
        if idx
          cols[idx] = sg[:e]
        else
          cols << sg[:e]
          idx = cols.size - 1
        end
        sg[:col] = idx
      end
      cl.each { |sg| sg[:cols] = cols.size }
    end
    segs
  end

  def gcal_hm(minutes)
    format('%02d:%02d', minutes / 60, minutes % 60)
  end
end
