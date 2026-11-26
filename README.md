# Redmine GCal Events

A shared **event calendar for Redmine** with two-way sync to **Google Calendar**. Events and issues with dates sit side by side
in month, week, day and list views; both can be moved to another day by drag and drop.

*[Deutsche Kurzfassung weiter unten.](#deutsch)*

## Features

- **Month, week, day and list views**, search, category filter, "only mine".
- **Drag and drop**: move events (and resize them in the time grid) or move issues by whole days. Redmine's issue rules still apply.
- **Issues in the calendar**: choose which trackers appear; issues need a start or due date.
- **Categories** with colours (one line per category in the settings: `Name | #rrggbb`).
- **Google Calendar sync** through a service account: events in both directions, issues Redmine → Google only (a read-only mirror).
  The service account key is stored encrypted with Redmine's `secret_key_base`.
- **Access**: only with the permission *View events* / *Manage events* (per role), or every signed-in user may look; per-project module *Events*.
- Optional: events tab on contacts and companies when the RedmineUP CRM plugin is installed, a "My page" block, and an option to replace Redmine's
  standard calendar.
- German, English and Turkish.

## Requirements

| | |
|---|---|
| Redmine | **7.0** (tested with 7.0.3) |
| Database | any supported by Redmine |
| Extra gems | none (Google is called over HTTPS with the standard library) |

## Installation

```sh
cd redmine/plugins
git clone https://github.com/baysal73/redmine_gcal_events.git
cd ..
bundle exec rake redmine:plugins:migrate RAILS_ENV=production
# restart Redmine
```

## Google Calendar setup (optional)

1. In the Google Cloud console create a **service account** and download its JSON key (enable the *Google Calendar API* for the project).
2. In Google Calendar share the calendar with the service account's e-mail address, with permission *Make changes to events*.
3. In Redmine: *Administration → Plugins → Redmine GCal Events → Configure*. Enable the sync, enter the **Calendar ID** and paste the JSON key
   (or run `rake redmine_gcal_events:import_credentials FILE=/path/key.json`). Use *Test connection* to check it.
4. The sync runs in the background (interval in the settings). Run it by hand with `rake redmine_gcal_events:sync` (`MODE=readonly` only reads from Google).

Never commit or share the JSON key; the plugin stores it encrypted, so changing Redmine's `secret_key_base` means pasting the key again.

## Works with Redmine Modern UI

[Redmine Modern UI](https://github.com/baysal73/redmine_modern_ui) finds this plugin automatically and shows the calendar in its sidebar (`g c`),
with create / edit / delete in a dialog. No configuration needed. Any other plugin can be found the same way if it offers the same small
interface, see [`calendar_backend.rb`](https://github.com/baysal73/redmine_modern_ui/blob/main/lib/redmine_modern_ui/calendar_backend.rb).

## Development

```sh
# inside a Redmine checkout with this plugin in plugins/
RAILS_ENV=test bundle exec rake redmine:plugins:migrate
RAILS_ENV=test bundle exec rake redmine:plugins:test NAME=redmine_gcal_events
```

## License

[GPL-2.0-or-later](LICENSE), like Redmine.

---

## Deutsch

**Redmine GCal Events** ist ein gemeinsamer Terminkalender für Redmine mit Abgleich zu Google Kalender. Termine und Tickets mit Datum
erscheinen in Monats-, Wochen-, Tages- und Listenansicht und lassen sich per Drag-and-drop verschieben.
Voraussetzung: Redmine 7.0. Installation: Plugin nach `redmine/plugins` klonen, `rake redmine:plugins:migrate`, Redmine neu starten.
Die Google-Anbindung (Dienstkonto) ist optional und steht oben beschrieben. Lizenz: GPL-2.0-or-later.
