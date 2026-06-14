# Design: Migrate qCal Calendar to khal+vdirsyncer

## Summary

Replace the Go-based CalDAV client (`qcal`) and Python wrapper (`qcal-wrapper.py`) with `khal` CLI reading from a user-managed `vdirsyncer`-synced vdir. The QML widget remains the same UI layer, calling `khal` directly via `Process` instead of the Python wrapper.

## Architecture

```
Before:  QML -> qcal-wrapper.py -> qcal (Go) -> CalDAV server
After:   QML -> khal CLI -> local vdir <- vdirsyncer (user-managed) -> CalDAV server
```

The plugin no longer manages CalDAV credentials, discovery, or sync. vdirsyncer is configured and run by the user independently (systemd timer, cron, manual). The plugin only reads/writes through khal against the local vdir.

## Removals

- `qcal/` submodule and `.gitmodules` entry
- `qcal-wrapper.py` (entire 1500-line wrapper: parsing, ICS feeds, CalDAV discovery, keyring, notifications)
- `setup.sh` (Go build step no longer needed)
- Settings: `caldavUrl`, `caldavUsername`, `caldavPassword`
- ICS feed commands (`add-ics`, `remove-ics`, `list-ics`)
- ICS feed parsing code (~400 lines of `parse_ics`, `_expand_rrule`, etc.)

## Files changed

### `CalendarWidget.qml`

All `Process` calls switch from `python3 qcal-wrapper.py <cmd>` to `khal` CLI invocations. Notifications dedup handled in QML via a JSON cache file.

**Process mappings:**

| Operation | New command | Output handling |
|---|---|---|
| List events | `khal list --json "start,end,summary,location,description,calendar,uid,all-day,recurring,categories" <today> <today+Nd>` | Parse `--json` array directly |
| Calendar filter | If `calendarFilter` is non-empty, pass `-a <cal>` for each comma-separated name | Multiple `-a` flags |
| Add event (timed) | `khal new -a <cal> <start> <end> <summary> --location <loc> --json "..."` | Parse JSON response for success |
| Add event (all-day) | `khal new -a <cal> <start> <end> <summary> --location <loc> --json "..."` | Use date-only format |
| Edit event | Read `.ics` from vdir, modify fields, write back | Parse+modify+write `.ics` text |
| Delete event | Remove `<uid>.ics` file from vdir calendar directory | File removal, then refresh events |
| List calendars | `khal printcalendars` | Parse plain text output |
| Notifications | `khal list --json "uid,start,summary,location,all-day" --notstarted <now> <now+Nmin>` | Dedup in QML |

**Notification dedup:**
- QML notify timer runs every 60s
- Runs `khal list --json --notstarted <now> <now+Nmin>` 
- Compares UIDs against persisted state via `pluginService.savePluginData`/`loadPluginData` (key: `_notifiedEvents`)
- Stores `{uid: iso_timestamp}` map, prunes entries older than 24h
- New UIDs fire `notify-send` via `Process`

### `CalendarSettings.qml`

- Remove: CalDAV URL, Username, Password fields
- Add: `StringSetting` for calendar filter (comma-separated names, empty = all)
- Keep: look-ahead, refresh interval, show location, show calendar name, notifications toggle, notify minutes

### `plugin.json`

- Version: `2.0.0`
- Description: update to reflect khal+vdirsyncer
- `requires`: drop `python3`

### `README.md`

Rewrite to document khal+vdirsyncer setup, drop CalDAV/ICS instructions, update dependencies.

## Settings

| Setting | Type | Default |
|---|---|---|
| Calendar filter | String (comma-separated names, empty=all) | `""` |
| Vdir base path | String (path to khal vdir calendars dir) | `~/.local/share/khal/calendars/` |
| Look-ahead (days) | Slider 1-30 | 7 |
| Refresh interval (minutes) | Slider 1-30 | 5 |
| Show event location | Toggle | On |
| Show calendar name | Toggle | Off |
| Desktop notifications | Toggle | On |
| Notify before (minutes) | Slider 1-60 | 15 |

## What stays the same

- Bar pill display (horizontal: next event + time; vertical: count + "cal")
- Popout panel with grouped event list by day
- Add/edit/delete event forms in the popout
- Color-coded all-day and timed events
- Last updated timestamp
- `plugin.json` structure (id, type, capabilities)
- MIT license

## Dependencies

- `khal` (runtime)
- `notify-send` (optional, for desktop notifications)
- No more: `go`, `python3`, `secret-tool`

## Events JSON contract (khal --json output)

The QML expects events in a specific shape. khal's `--json` output provides these fields:

| khal field | Maps to QML field | Notes |
|---|---|---|
| `start` | `start` | ISO 8601 datetime or date |
| `end` | `end` | ISO 8601 datetime or date |
| `summary` | `title` | Rename in parsing |
| `location` | `location` | Direct match |
| `description` | `description` | Direct match |
| `calendar` | `calendarName` | Calendar display name |
| `uid` | `uid` | For edit/delete targeting |
| `all-day` | `allDay` | Boolean |
| `recurring` | — | Informational (read-only edit) |

The wrapper previously added `calendarIndex` (integer) and `filename` (UUID.ics). With khal we use `calendar` (name string) and `uid` instead. The QML must be updated to key off these new fields.

## Edit/Delete strategy

khal's `edit` command is interactive (opens $EDITOR), which is impractical for a GUI plugin.

**Edit:** Read the event's `.ics` file from `<vdir>/<calendar>/<uid>.ics`, modify fields via string replacement, write back. khal picks up changes on next operation.

**Delete:** Remove `<uid>.ics` from the vdir calendar directory.

Both operations use the `vdirBasePath` setting (default `~/.local/share/khal/calendars/`) and the event's `calendar` + `uid` fields to locate the file. The QML runs shell commands (`cp`/`rm`, or reads/writes via `Process` stdout) to manipulate the files.

## Migration path

No automatic migration from the old qcal config. Users set up vdirsyncer independently and khal reads the synced vdir. The plugin's settings are independent display preferences that don't need migration.
