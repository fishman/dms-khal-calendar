# qCal Calendar — DankMaterialShell Plugin

A DankBar widget that shows upcoming calendar events from a khal-managed vdir, with a full popout panel for viewing, creating, editing, and deleting events.

![type:widget](https://img.shields.io/badge/type-widget-blue)
![capability:dankbar-widget](https://img.shields.io/badge/capability-dankbar--widget-green)

![screenshot](screenshot.png)

## Features

- Works with any CalDAV server via vdirsyncer (iCloud, Google, Nextcloud, etc.)
- All khal calendars available — filter which ones appear in the widget
- Create, edit, and delete events directly from the popout
- Desktop notifications before upcoming events
- Per-calendar name display and event location display
- Configurable look-ahead window and refresh interval

## Architecture

```
QML widget → khal CLI → local vdir ← vdirsyncer (user-managed) → CalDAV server
```

The plugin reads and writes events through khal against a local vdir directory. vdirsyncer handles CalDAV synchronization independently — configure it separately with a systemd timer or cron job.

## Bar Display

- **Horizontal pill**: shows the next upcoming event with time and title (e.g. `14:00 Meeting`)
- **Vertical pill**: shows the total event count with a "cal" label

## Popout Panel

- Grouped event list by day with time ranges
- Color-coded all-day and timed events
- Click an event to edit title, time, and location
- Add new events with calendar selection, date/time pickers, and optional location
- Last updated timestamp

## Prerequisites

- [khal](https://github.com/pimutils/khal) (`pip install khal`)
- [vdirsyncer](https://github.com/pimutils/vdirsyncer) (`pip install vdirsyncer`)
- `notify-send` (optional, for desktop notifications)

## Setup

### 1. Configure vdirsyncer

Create `~/.config/vdirsyncer/config` with your CalDAV accounts. Example for Google:

```ini
[general]
status_path = ~/.vdirsyncer/status/

[pair google]
a = google_remote
b = google_local
collections = ["from a", "from b"]

[storage google_remote]
type = google_calendar
token_file = ~/.vdirsyncer/google_token
client_id = YOUR_CLIENT_ID
client_secret = YOUR_CLIENT_SECRET

[storage google_local]
type = filesystem
path = ~/.vdirsyncer/calendars/google/
fileext = .ics
```

Run discovery and initial sync:
```bash
vdirsyncer discover google
vdirsyncer sync
```

### 2. Configure khal

Create `~/.config/khal/config`:

```ini
[calendars]
[[google_local]]
path = ~/.vdirsyncer/calendars/google/*
type = discover

[locale]
timeformat = %H:%M
dateformat = %Y-%m-%d
longdateformat = %Y-%m-%d
datetimeformat = %Y-%m-%d %H:%M
longdatetimeformat = %Y-%m-%d %H:%M

[default]
default_calendar = YourCalendarName
```

### 3. Install the plugin

```bash
git clone https://github.com/szabolcsf/dms-qcal-calendar.git
cp -r dms-qcal-calendar ~/.config/DankMaterialShell/plugins/qcalCalendar
```

Then enable the plugin in DMS Settings → Plugins, and add it to your DankBar.

### 4. Configure plugin settings

In the plugin settings, set:
- **Vdir base path**: `~/.local/share/khal/calendars/` (or your custom path)
- **Calendar filter**: comma-separated calendar names to show, or leave empty for all

## Settings

| Setting | Description | Default |
|---|---|---|
| Calendar filter | Comma-separated calendar names to show (empty = all) | — |
| Vdir base path | Path to khal's vdir calendars directory | `~/.local/share/khal/calendars/` |
| Look-ahead (days) | How many days into the future to show events | 7 |
| Refresh interval (minutes) | How often to fetch events | 5 |
| Show event location | Display location for events that have one | On |
| Show calendar name | Display which calendar each event belongs to | Off |
| Desktop notifications | Send a notification before upcoming events | On |
| Notify before (minutes) | How far in advance to notify | 15 |

## Compositors

Tested on Niri. Should work on any compositor supported by DankMaterialShell.

## License

MIT
