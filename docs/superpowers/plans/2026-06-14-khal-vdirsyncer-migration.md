# khal+vdirsyncer Migration Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace qcal Go-based CalDAV client and Python wrapper with khal CLI reading from user-managed vdirsyncer-synced vdir.

**Architecture:** QML calls khal CLI via Process for list/add. Edit/delete manipulate .ics files directly in the vdir. vdirsyncer is user-managed (configured separately). No Python dependency.

**Tech Stack:** QML (Quickshell/DMS plugin), khal CLI, notify-send, shell commands (sed, cat, rm)

---

## Event Object Shape Change

Old shape (from qcal-wrapper):
```
{title, start, end, allDay, location, description, calendarIndex, filename}
```

New shape (from khal JSON):
```
{title, start, end, allDay, location, description, calendar, uid, calendarColor}
```

- `calendar` (string name) replaces `calendarIndex` (int) — used for filter and display
- `uid` (string) replaces `filename` (UUID.ics) — used for edit/delete targeting
- `calendarColor` (string|null) — for color coding
- `start`/`end` format: `"YYYY-MM-DD HH:MM"` (timed) or `"YYYY-MM-DD"` (all-day)
- `allDay` is boolean (converted from string "True"/"False" in khal JSON)

khal `list --json` outputs one JSON array per day (each day on its own line). QML must parse each line and merge.

---

### Task 1: Remove old dependencies

**Files:**
- Remove: `qcal/` directory
- Remove: `qcal-wrapper.py`
- Remove: `setup.sh`
- Modify: `.gitmodules`
- Modify: `.gitignore`

- [ ] **Step 1: Remove qcal submodule**

```bash
git -C /home/timebomb/git/opencode/dms-qcal-calendar submodule deinit -f qcal
git -C /home/timebomb/git/opencode/dms-qcal-calendar rm -f qcal
```

- [ ] **Step 2: Remove old files and update .gitmodules**

```bash
cd /home/timebomb/git/opencode/dms-qcal-calendar
rm -f qcal-wrapper.py setup.sh
rm -f .gitmodules
```

- [ ] **Step 3: Update .gitignore**

Remove any qcal-specific entries if present. Read the file first, then update.

- [ ] **Step 4: Commit**

```bash
git -C /home/timebomb/git/opencode/dms-qcal-calendar add -A
git -C /home/timebomb/git/opencode/dms-qcal-calendar commit -m "chore: remove qcal submodule, wrapper, and setup.sh

Co-Authored-By: Claude <noreply@anthropic.com>"
```

---

### Task 2: Update plugin.json

**Files:**
- Modify: `plugin.json`

- [ ] **Step 1: Update plugin.json**

Read the current file, then replace with:

```json
{
  "id": "qcalCalendar",
  "name": "qCal Calendar",
  "description": "Calendar widget using khal and vdirsyncer for CalDAV sync",
  "version": "2.0.0",
  "author": "Szabolcs Fazekas",
  "icon": "calendar_month",
  "type": "widget",
  "capabilities": ["dankbar-widget"],
  "component": "./CalendarWidget.qml",
  "settings": "./CalendarSettings.qml",
  "permissions": ["settings_read", "settings_write", "process"],
  "requires": ["khal"]
}
```

- [ ] **Step 2: Commit**

```bash
git -C /home/timebomb/git/opencode/dms-qcal-calendar add plugin.json
git -C /home/timebomb/git/opencode/dms-qcal-calendar commit -m "chore: bump to 2.0.0, switch requires to khal

Co-Authored-By: Claude <noreply@anthropic.com>"
```

---

### Task 3: Rewrite CalendarSettings.qml

**Files:**
- Modify: `CalendarSettings.qml`

- [ ] **Step 1: Replace settings UI**

Remove CalDAV URL/Username/Password fields. Add calendar filter and vdir path. Keep display/notification settings.

Replace the entire file content:

```qml
import QtQuick
import Quickshell
import qs.Common
import qs.Widgets
import qs.Modules.Plugins

PluginSettings {
    id: root
    pluginId: "qcalCalendar"

    StyledText {
        text: "Calendar Configuration"
        font.pixelSize: Theme.fontSizeLarge
        font.weight: Font.Bold
        color: Theme.surfaceText
    }

    StringSetting {
        settingKey: "calendarFilter"
        label: "Calendar filter"
        description: "Comma-separated calendar names to show (empty = all). Use 'khal printcalendars' to see available names."
        placeholder: "personal,work"
    }

    StringSetting {
        settingKey: "vdirBasePath"
        label: "Vdir base path"
        description: "Path to khal's vdir calendars directory (where .ics files live)."
        placeholder: Quickshell.env("HOME") + "/.local/share/khal/calendars/"
    }

    StyledText {
        text: "Display"
        font.pixelSize: Theme.fontSizeLarge
        font.weight: Font.Bold
        color: Theme.surfaceText
    }

    SliderSetting {
        settingKey: "lookAheadDays"
        label: "Look-ahead (days)"
        description: "How many days into the future to show events"
        minimum: 1
        maximum: 30
        defaultValue: 7
    }

    SliderSetting {
        settingKey: "refreshInterval"
        label: "Refresh interval (minutes)"
        description: "How often to fetch events"
        minimum: 1
        maximum: 30
        defaultValue: 5
    }

    ToggleSetting {
        settingKey: "showLocation"
        label: "Show event location"
        description: "Display the location for events that have one"
        defaultValue: true
    }

    ToggleSetting {
        settingKey: "showCalendarName"
        label: "Show calendar name"
        description: "Display which calendar each event belongs to"
        defaultValue: false
    }

    ToggleSetting {
        settingKey: "notificationsEnabled"
        label: "Desktop notifications"
        description: "Send a notification before upcoming events"
        defaultValue: true
    }

    SliderSetting {
        settingKey: "notifyMinutes"
        label: "Notify before (minutes)"
        description: "How many minutes before an event to send a notification"
        minimum: 1
        maximum: 60
        defaultValue: 15
    }
}
```

- [ ] **Step 2: Commit**

```bash
git -C /home/timebomb/git/opencode/dms-qcal-calendar add CalendarSettings.qml
git -C /home/timebomb/git/opencode/dms-qcal-calendar commit -m "feat: rewrite settings for khal+vdirsyncer

Co-Authored-By: Claude <noreply@anthropic.com>"
```

---

### Task 4: Rewrite CalendarWidget.qml — properties, settings, and fetchEvents

**Files:**
- Modify: `CalendarWidget.qml`

This is a large file rewrite split across tasks 4-9. Start with the property declarations, settings loading, and event fetching.

- [ ] **Step 1: Replace property declarations (lines 1-70)**

Replace all property declarations and the `wrapperPath` property. Remove `caldavUrl`, `caldavUsername`, `caldavPassword`, `_lastSyncedCreds`, `_credsSeeded`, `wrapperPath`. Keep event/form state properties. Add new properties.

The replacement block for the top section (from `PluginComponent {` through `wrapperPath`):

```qml
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Widgets
import qs.Modules.Plugins

PluginComponent {
    id: root

    // ── Persisted settings ──────────────────────────────────────────
    property string calendarFilter: ""
    property string vdirBasePath: ""
    property int lookAheadDays: 7
    property int refreshInterval: 5
    property bool showLocation: true
    property bool showCalendarName: false
    property bool notificationsEnabled: true
    property int notifyMinutes: 15

    // ── Runtime state ───────────────────────────────────────────────
    property var events: []
    property int eventCount: 0
    property bool isLoading: true
    property bool hasError: false
    property string errorText: ""
    property string lastUpdated: ""
    property var calendars: []            // [{name: string}]
    property bool showAddForm: false
    property string addError: ""

    // New event form state
    property int addCalendarIdx: 0
    property string addTitle: ""
    property var addStartDate: new Date()
    property var addEndDate: {
        var d = new Date();
        d.setHours(d.getHours() + 1);
        return d;
    }
    property bool addAllDay: false
    property string addLocation: ""

    // Edit event form state
    property bool showEditForm: false
    property var editEvent: null
    property string editTitle: ""
    property var editStartDate: new Date()
    property var editEndDate: new Date()
    property bool editAllDay: false
    property string editError: ""
    property string editLocation: ""

    // ── Internal ────────────────────────────────────────────────────
    property string _pendingOutput: ""
    property string _notifyOutput: ""
    property string _addOutput: ""
    property string _calOutput: ""
    property string _editOutput: ""
    property string _deleteOutput: ""
    property string _notifyWindowStart: ""
```

- [ ] **Step 2: Replace loadSettings and remove seed/sync functions (lines 72-166)**

Replace `loadSettings()`, remove `seedCredsFromConfig()`, remove `syncQcalConfig()`, remove `seedProc`, remove `syncProc`, remove `_syncOutput`. Keep `Component.onCompleted` and `Timer` for settings reload.

```qml
    // ── Load settings ───────────────────────────────────────────────
    function loadSettings() {
        if (!pluginService || !pluginService.loadPluginData) return;
        calendarFilter = pluginService.loadPluginData(pluginId, "calendarFilter", "") || "";
        vdirBasePath = pluginService.loadPluginData(pluginId, "vdirBasePath", Quickshell.env("HOME") + "/.local/share/khal/calendars/") || "";
        lookAheadDays = pluginService.loadPluginData(pluginId, "lookAheadDays", 7) || 7;
        refreshInterval = pluginService.loadPluginData(pluginId, "refreshInterval", 5) || 5;
        showLocation = pluginService.loadPluginData(pluginId, "showLocation", true) !== false;
        showCalendarName = pluginService.loadPluginData(pluginId, "showCalendarName", false) === true;
        notificationsEnabled = pluginService.loadPluginData(pluginId, "notificationsEnabled", true) !== false;
        notifyMinutes = pluginService.loadPluginData(pluginId, "notifyMinutes", 15) || 15;
    }

    Component.onCompleted: {
        loadSettings();
        fetchEvents();
        fetchCalendars();
    }

    Timer {
        interval: 3000
        running: true
        repeat: true
        onTriggered: root.loadSettings()
    }
```

- [ ] **Step 3: Replace fetchEvents (lines 202-241)**

Replace `fetchEvents()` and `fetchProc` to use `khal list --json`. Handle:
- Building the khal command
- Calendar filter (`-a` flags)
- Parsing multiple JSON arrays (one per day, each on a line)
- Mapping field names from khal to QML shape

```qml
    // ── Fetch events ────────────────────────────────────────────────
    function fetchEvents() {
        _pendingOutput = "";
        var today = new Date();
        var endDate = new Date(today);
        endDate.setDate(endDate.getDate() + lookAheadDays);
        var startStr = today.getFullYear() + "-" + pad2(today.getMonth() + 1) + "-" + pad2(today.getDate());
        var endStr = endDate.getFullYear() + "-" + pad2(endDate.getMonth() + 1) + "-" + pad2(endDate.getDate());

        var cmd = ["khal", "list", startStr, endStr,
            "--json", "start", "--json", "end", "--json", "title",
            "--json", "calendar", "--json", "calendar-color", "--json", "uid",
            "--json", "all-day", "--json", "location", "--json", "description"];

        // Add calendar filter flags
        if (calendarFilter) {
            var names = calendarFilter.split(",");
            for (var i = 0; i < names.length; i++) {
                var name = names[i].trim();
                if (name) {
                    cmd.push("-a");
                    cmd.push(name);
                }
            }
        }

        fetchProc.command = cmd;
        fetchProc.running = true;
    }

    Process {
        id: fetchProc
        running: false
        stdout: SplitParser {
            onRead: data => { root._pendingOutput += data + "\n"; }
        }
        onExited: (exitCode, exitStatus) => {
            try {
                if (exitCode !== 0) {
                    root.hasError = true;
                    root.errorText = "khal returned error code " + exitCode;
                } else {
                    var lines = root._pendingOutput.trim().split("\n");
                    var allEvents = [];
                    for (var i = 0; i < lines.length; i++) {
                        var line = lines[i].trim();
                        if (!line) continue;
                        try {
                            var dayEvents = JSON.parse(line);
                            for (var j = 0; j < dayEvents.length; j++) {
                                var ev = dayEvents[j];
                                allEvents.push({
                                    title: ev.title || "(no title)",
                                    start: ev.start || "",
                                    end: ev.end || "",
                                    allDay: ev["all-day"] === "True",
                                    location: ev.location || "",
                                    description: ev.description || "",
                                    calendar: ev.calendar || "",
                                    calendarColor: ev["calendar-color"] || null,
                                    uid: ev.uid || ""
                                });
                            }
                        } catch (e) {
                            // skip unparseable lines
                        }
                    }
                    root.events = allEvents;
                    root.eventCount = allEvents.length;
                    root.hasError = false;
                }
            } catch (e) {
                root.hasError = true;
                root.errorText = "Failed to parse events: " + e;
            }
            root.isLoading = false;

            var now = new Date();
            root.lastUpdated = pad2(now.getHours()) + ":" + pad2(now.getMinutes());
        }
    }
```

- [ ] **Step 4: Commit**

```bash
git -C /home/timebomb/git/opencode/dms-qcal-calendar add CalendarWidget.qml
git -C /home/timebomb/git/opencode/dms-qcal-calendar commit -m "feat: rewrite properties, settings, and fetchEvents for khal

Co-Authored-By: Claude <noreply@anthropic.com>"
```

---

### Task 5: Rewrite fetchCalendars

**Files:**
- Modify: `CalendarWidget.qml`

- [ ] **Step 1: Replace fetchCalendars and calProc (lines 243-264)**

Replace to use `khal printcalendars` (plain text, one calendar per line):

```qml
    // ── Fetch calendars (for add form and calendar name display) ────
    function fetchCalendars() {
        _calOutput = "";
        calProc.command = ["khal", "printcalendars"];
        calProc.running = true;
    }

    Process {
        id: calProc
        running: false
        stdout: SplitParser {
            onRead: data => { root._calOutput += data + "\n"; }
        }
        onExited: {
            var lines = root._calOutput.trim().split("\n");
            var calList = [];
            for (var i = 0; i < lines.length; i++) {
                var name = lines[i].trim();
                if (name) {
                    calList.push({name: name});
                }
            }
            root.calendars = calList;
        }
    }
```

- [ ] **Step 2: Commit**

```bash
git -C /home/timebomb/git/opencode/dms-qcal-calendar add CalendarWidget.qml
git -C /home/timebomb/git/opencode/dms-qcal-calendar commit -m "feat: rewrite fetchCalendars for khal printcalendars

Co-Authored-By: Claude <noreply@anthropic.com>"
```

---

### Task 6: Rewrite addEvent

**Files:**
- Modify: `CalendarWidget.qml`

- [ ] **Step 1: Replace addEvent and addProc (lines 283-337)**

Replace to use `khal new` with `--json` flags. The command builds the date/time string and passes location.

```qml
    // ── Add event ───────────────────────────────────────────────────
    function pad2(n) { return ("0" + n).slice(-2); }

    function formatKhalDate(d) {
        return "" + d.getFullYear() + "-" + pad2(d.getMonth() + 1) + "-" + pad2(d.getDate());
    }

    function formatKhalTime(d) {
        return pad2(d.getHours()) + ":" + pad2(d.getMinutes());
    }

    function addEvent() {
        if (!addTitle) return;
        if (addCalendarIdx < 0 || addCalendarIdx >= calendars.length) {
            addError = "No calendar selected";
            return;
        }

        var calName = calendars[addCalendarIdx].name;
        var cmd = ["khal", "new", "-a", calName,
            "--json", "uid", "--json", "start"];

        if (addAllDay) {
            cmd.push(formatKhalDate(addStartDate));
            // All-day end is exclusive: next day
            var endD = new Date(addStartDate.getTime() + 86400000);
            cmd.push(formatKhalDate(endD));
        } else {
            var startDt = formatKhalDate(addStartDate) + " " + formatKhalTime(addStartDate);
            var endDt = formatKhalDate(addEndDate) + " " + formatKhalTime(addEndDate);
            cmd.push(startDt);
            cmd.push(endDt);
        }

        cmd.push(addTitle);

        if (addLocation) {
            cmd.push("--location");
            cmd.push(addLocation);
        }

        _addOutput = "";
        addProc.command = cmd;
        addProc.running = true;
    }

    Process {
        id: addProc
        running: false
        stdout: SplitParser {
            onRead: data => { root._addOutput += data + "\n"; }
        }
        stderr: SplitParser {
            onRead: data => { root._addOutput += data + "\n"; }
        }
        onExited: (exitCode, exitStatus) => {
            if (exitCode === 0) {
                root.addTitle = "";
                root.addLocation = "";
                root.addStartDate = new Date();
                var d = new Date();
                d.setHours(d.getHours() + 1);
                root.addEndDate = d;
                root.addError = "";
                root.showAddForm = false;
                root.fetchEvents();
            } else {
                root.addError = root._addOutput.trim() || "Failed to add event";
            }
        }
    }
```

- [ ] **Step 2: Commit**

```bash
git -C /home/timebomb/git/opencode/dms-qcal-calendar add CalendarWidget.qml
git -C /home/timebomb/git/opencode/dms-qcal-calendar commit -m "feat: rewrite addEvent for khal new

Co-Authored-By: Claude <noreply@anthropic.com>"
```

---

### Task 7: Implement edit and delete via .ics file manipulation

**Files:**
- Modify: `CalendarWidget.qml`

- [ ] **Step 1: Replace edit/delete functions and processes (lines 339-447)**

The edit flow: read .ics file → modify in JS → write back with shell redirect.
The delete flow: `rm` the .ics file.

```qml
    // ── Edit event ────────────────────────────────────────────────────
    function openEditForm(ev) {
        editEvent = ev;
        editTitle = ev.title;
        editAllDay = ev.allDay;
        editLocation = ev.location || "";
        editError = "";

        if (ev.allDay) {
            var parts = ev.start.split("-");
            editStartDate = new Date(parseInt(parts[0]), parseInt(parts[1]) - 1, parseInt(parts[2]));
            var eParts = ev.end.split("-");
            editEndDate = new Date(parseInt(eParts[0]), parseInt(eParts[1]) - 1, parseInt(eParts[2]));
        } else {
            // khal format: "YYYY-MM-DD HH:MM"
            var sParts = ev.start.split(" ");
            var sDate = sParts[0].split("-");
            var sTime = sParts.length > 1 ? sParts[1].split(":") : [0, 0];
            editStartDate = new Date(parseInt(sDate[0]), parseInt(sDate[1]) - 1, parseInt(sDate[2]),
                                      parseInt(sTime[0]), parseInt(sTime[1]));

            var eParts2 = ev.end.split(" ");
            var eDate = eParts2[0].split("-");
            var eTime = eParts2.length > 1 ? eParts2[1].split(":") : [0, 0];
            editEndDate = new Date(parseInt(eDate[0]), parseInt(eDate[1]) - 1, parseInt(eDate[2]),
                                    parseInt(eTime[0]), parseInt(eTime[1]));
        }

        showEditForm = true;
        showAddForm = false;
    }

    function icsPath() {
        if (!editEvent || !editEvent.uid || !editEvent.calendar) return "";
        return vdirBasePath + "/" + editEvent.calendar + "/" + editEvent.uid + ".ics";
    }

    function saveEdit() {
        if (!editEvent || !editEvent.uid) return;
        var path = icsPath();
        if (!path) { editError = "Cannot locate event file"; return; }

        // Build sed commands as a single script
        var sedCmds = "";

        // Escape title for sed: backslash-escape & and use | as delimiter
        var escapedTitle = editTitle.replace(/\\/g, "\\\\").replace(/&/g, "\\&");
        sedCmds += "sed -i 's|^SUMMARY:.*|SUMMARY:" + escapedTitle + "|' " + path + "; ";

        if (editAllDay) {
            var sd = formatKhalDate(editStartDate);
            sedCmds += "sed -i 's|^DTSTART[^:]*:.*|DTSTART;VALUE=DATE:" + sd + "|' " + path + "; ";
            // All-day end is exclusive: next day
            var ed = new Date(editStartDate.getTime() + 86400000);
            sedCmds += "sed -i 's|^DTEND[^:]*:.*|DTEND;VALUE=DATE:" + formatKhalDate(ed) + "|' " + path + "; ";
        } else {
            var st = formatKhalDate(editStartDate) + "T" + formatKhalTime(editStartDate).replace(":", "") + "00";
            var et = formatKhalDate(editEndDate) + "T" + formatKhalTime(editEndDate).replace(":", "") + "00";
            sedCmds += "sed -i 's|^DTSTART[^:]*:.*|DTSTART:" + st + "|' " + path + "; ";
            sedCmds += "sed -i 's|^DTEND[^:]*:.*|DTEND:" + et + "|' " + path + "; ";
        }

        // Location: add or replace
        var escapedLoc = editLocation.replace(/\\/g, "\\\\").replace(/&/g, "\\&");
        if (escapedLoc) {
            sedCmds += "if grep -q '^LOCATION:' " + path + "; then sed -i 's|^LOCATION:.*|LOCATION:" + escapedLoc + "|' " + path + "; else sed -i 's|^END:VEVENT|LOCATION:" + escapedLoc + "\\nEND:VEVENT|' " + path + "; fi";
        }

        _editOutput = "";
        editProc.command = ["sh", "-c", sedCmds];
        editProc.running = true;
    }

    function deleteEvent() {
        if (!editEvent || !editEvent.uid) return;
        var path = icsPath();
        if (!path) { editError = "Cannot locate event file"; return; }
        _deleteOutput = "";
        deleteProc.command = ["rm", path];
        deleteProc.running = true;
    }

    Process {
        id: editProc
        running: false
        stdout: SplitParser {
            onRead: data => { root._editOutput += data + "\n"; }
        }
        stderr: SplitParser {
            onRead: data => { root._editOutput += data + "\n"; }
        }
        onExited: (exitCode, exitStatus) => {
            if (exitCode === 0) {
                root.showEditForm = false;
                root.editEvent = null;
                root.editError = "";
                root.fetchEvents();
            } else {
                root.editError = root._editOutput.trim() || "Failed to save changes";
            }
        }
    }

    Process {
        id: deleteProc
        running: false
        stdout: SplitParser {
            onRead: data => { root._deleteOutput += data + "\n"; }
        }
        stderr: SplitParser {
            onRead: data => { root._deleteOutput += data + "\n"; }
        }
        onExited: (exitCode, exitStatus) => {
            if (exitCode === 0) {
                root.showEditForm = false;
                root.editEvent = null;
                root.editError = "";
                root.fetchEvents();
            } else {
                root.editError = root._deleteOutput.trim() || "Failed to delete event";
            }
        }
    }
```

- [ ] **Step 2: Commit**

```bash
git -C /home/timebomb/git/opencode/dms-qcal-calendar add CalendarWidget.qml
git -C /home/timebomb/git/opencode/dms-qcal-calendar commit -m "feat: implement edit/delete via vdir .ics file manipulation

Co-Authored-By: Claude <noreply@anthropic.com>"
```

---

### Task 8: Implement notifications in QML

**Files:**
- Modify: `CalendarWidget.qml`

- [ ] **Step 1: Replace checkNotifications and notifyProc (lines 266-280)**

Replace to use `khal at` with `--notstarted` and `--json` flags. Dedup via pluginService.

```qml
    // ── Check notifications ─────────────────────────────────────────
    function checkNotifications() {
        var now = new Date();
        _notifyWindowStart = now.toISOString();  // capture for onExited

        var startStr = now.getFullYear() + "-" + pad2(now.getMonth() + 1) + "-" + pad2(now.getDate())
                       + " " + pad2(now.getHours()) + ":" + pad2(now.getMinutes());

        var cmd = ["khal", "at", startStr, "--notstarted",
            "--json", "uid", "--json", "start", "--json", "title",
            "--json", "location", "--json", "all-day"];
        if (calendarFilter) {
            var names = calendarFilter.split(",");
            for (var i = 0; i < names.length; i++) {
                var name = names[i].trim();
                if (name) { cmd.push("-a"); cmd.push(name); }
            }
        }

        _notifyOutput = "";
        notifyProc.command = cmd;
        notifyProc.running = true;
    }

    Process {
        id: notifyProc
        running: false
        stdout: SplitParser {
            onRead: data => { root._notifyOutput += data + "\n"; }
        }
        onExited: (exitCode, exitStatus) => {
            if (exitCode !== 0 || !root._notifyOutput.trim()) return;

            // Load notified state
            var notified = {};
            try {
                var saved = pluginService.loadPluginData(pluginId, "_notifiedState", "");
                if (saved) notified = JSON.parse(saved);
            } catch (e) {}

            // Prune entries older than 24h
            var cutoffTime = new Date(new Date(root._notifyWindowStart).getTime() - 86400000);
            var cutoff = isNaN(cutoffTime.getTime()) ? "" : cutoffTime.toISOString();
            var pruned = {};
            for (var k in notified) {
                if (!cutoff || notified[k] > cutoff) pruned[k] = notified[k];
            }
            notified = pruned;

            // Parse events and notify for new ones
            try {
                var lines = root._notifyOutput.trim().split("\n");
                for (var i = 0; i < lines.length; i++) {
                    var line = lines[i].trim();
                    if (!line) continue;
                    try {
                        var dayEvents = JSON.parse(line);
                        for (var j = 0; j < dayEvents.length; j++) {
                            var ev = dayEvents[j];
                            var key = ev.uid || (ev.title + "|" + ev.start);
                            if (notified[key]) continue;

                            // Build notification body
                            var body = "";
                            if (ev["all-day"] !== "True") {
                                var startParts = ev.start.split(" ");
                                if (startParts.length > 1) body = startParts[1];
                            }
                            if (ev.location) body += (body ? "\n" : "") + ev.location;

                            // Fire notify-send
                            var notifyCmd = ["notify-send", "-i", "calendar", "-u", "normal",
                                "-a", "qCal Calendar", ev.title || "(no title)"];
                            if (body) notifyCmd.push(body);
                            notifyFireProc.command = notifyCmd;
                            notifyFireProc.running = true;

                            notified[key] = new Date().toISOString();
                        }
                    } catch (e2) {}
                }
            } catch (e) {}

            // Save notified state
            pluginService.savePluginData(pluginId, "_notifiedState", JSON.stringify(notified));
        }
    }

    Process {
        id: notifyFireProc
        running: false
        stdout: SplitParser { onRead: data => {} }
    }
```

- [ ] **Step 2: Commit**

```bash
git -C /home/timebomb/git/opencode/dms-qcal-calendar add CalendarWidget.qml
git -C /home/timebomb/git/opencode/dms-qcal-calendar commit -m "feat: implement notifications via khal at + QML dedup

Co-Authored-By: Claude <noreply@anthropic.com>"
```

---

### Task 9: Update bar pill, popout display, and helper functions for new event shape

**Files:**
- Modify: `CalendarWidget.qml`

- [ ] **Step 1: Update formatEventTime, formatEventEndTime, eventDateKey for khal format**

khal uses `"YYYY-MM-DD HH:MM"` format (space-separated date and time), not ISO `"YYYY-MM-DDTHH:MM:SS"`. Update the parsing functions.

Replace `formatEventTime` (lines 481-487):
```qml
    function formatEventTime(ev) {
        if (ev.allDay) return "All day";
        var parts = ev.start.split(" ");
        if (parts.length < 2) return "";
        return parts[1].substring(0, 5);
    }
```

Replace `formatEventEndTime` (lines 489-494):
```qml
    function formatEventEndTime(ev) {
        if (ev.allDay) return "";
        var parts = ev.end.split(" ");
        if (parts.length < 2) return "";
        return parts[1].substring(0, 5);
    }
```

Replace `eventDateKey` (lines 518-520):
```qml
    function eventDateKey(ev) {
        return ev.start.split(" ")[0];
    }
```

- [ ] **Step 2: Update calendarNameForIndex to use calendar name string**

Replace `calendarNameForIndex` (lines 544-549):
```qml
    function calendarNameForIndex(idxOrName) {
        // New events use calendar name string directly; old calendarIndex compat
        if (typeof idxOrName === "string") return idxOrName;
        if (calendars.length > idxOrName) return calendars[idxOrName].name;
        return "Calendar " + idxOrName;
    }
```

- [ ] **Step 3: Update eventDayPrefix and formatDateHeader for khal date format**

khal uses `"YYYY-MM-DD HH:MM"` (space-separated). The old code used `split("T")` for ISO format. Update both functions.

Replace `eventDayPrefix` (old lines 463-479):
```qml
    function eventDayPrefix(ev) {
        var datePart = ev.start.split(" ")[0];
        var parts = datePart.split("-");
        var d = new Date(parseInt(parts[0]), parseInt(parts[1]) - 1, parseInt(parts[2]));
        var now = new Date();
        var tomorrow = new Date(now);
        tomorrow.setDate(tomorrow.getDate() + 1);

        var dDay = d.getFullYear() * 10000 + (d.getMonth() + 1) * 100 + d.getDate();
        var nDay = now.getFullYear() * 10000 + (now.getMonth() + 1) * 100 + now.getDate();
        var tDay = tomorrow.getFullYear() * 10000 + (tomorrow.getMonth() + 1) * 100 + tomorrow.getDate();

        if (dDay === nDay) return "";
        if (dDay === tDay) return "Tmw ";
        var days = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
        return days[d.getDay()] + " ";
    }
```

Replace `formatDateHeader` (old lines 497-516):
```qml
    function formatDateHeader(dateStr) {
        // dateStr may be "2026-03-10" or "2026-03-10 15:30:00"
        var datePart = dateStr.split(" ")[0];
        var parts = datePart.split("-");
        var d = new Date(parseInt(parts[0]), parseInt(parts[1]) - 1, parseInt(parts[2]));
        var now = new Date();
        var tomorrow = new Date(now);
        tomorrow.setDate(tomorrow.getDate() + 1);

        var dDay = d.getFullYear() * 10000 + (d.getMonth() + 1) * 100 + d.getDate();
        var nDay = now.getFullYear() * 10000 + (now.getMonth() + 1) * 100 + now.getDate();
        var tDay = tomorrow.getFullYear() * 10000 + (tomorrow.getMonth() + 1) * 100 + tomorrow.getDate();

        var days = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
        var months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

        if (dDay === nDay) return "Today";
        if (dDay === tDay) return "Tomorrow";
        return days[d.getDay()] + ", " + months[d.getMonth()] + " " + d.getDate();
    }
```

- [ ] **Step 4: Update add form calendar picker**

In the add event form, the calendar picker previously used `calendars[index].name` + `calendars[index].host`. Since khal printcalendars only gives names, simplify. Find the calendar combo box in the form section and update the model/repeater to use just `name`.

- [ ] **Step 5: Update edit form for new event shape**

In the edit form, the old code shows `editEvent.filename` as the event identifier. The new code uses `editEvent.uid`. Update: remove any display of `filename`, and use `editEvent.calendar` for the calendar name display if shown.

- [ ] **Step 6: Update remaining references to old event object shape**

Search and replace throughout the file:
- `ev.calendarIndex` → `ev.calendar` (string name, not int index)
- `editEvent.filename` → `editEvent.uid`
- `.split("T")` in date parsing contexts → `.split(" ")[0]` for date part, `.split(" ")[1]` for time part
- Any references to removed properties: `calendars[index].host`, `_lastSyncedCreds`, `wrapperPath`

- [ ] **Step 7: Commit**

```bash
git -C /home/timebomb/git/opencode/dms-qcal-calendar add CalendarWidget.qml
git -C /home/timebomb/git/opencode/dms-qcal-calendar commit -m "feat: update display helpers and forms for new event shape

Co-Authored-By: Claude <noreply@anthropic.com>"
```

---

### Task 10: Rewrite README

**Files:**
- Modify: `README.md`

- [ ] **Step 1: Rewrite README for khal+vdirsyncer**

Replace the entire README content:

```markdown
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
```

- [ ] **Step 2: Commit**

```bash
git -C /home/timebomb/git/opencode/dms-qcal-calendar add README.md
git -C /home/timebomb/git/opencode/dms-qcal-calendar commit -m "docs: rewrite README for khal+vdirsyncer architecture

Co-Authored-By: Claude <noreply@anthropic.com>"
```

---

### Task 11: Final verification and cleanup

**Files:**
- Verify: `CalendarWidget.qml`
- Verify: `CalendarSettings.qml`
- Verify: `plugin.json`

- [ ] **Step 1: Verify no references to old dependencies**

```bash
cd /home/timebomb/git/opencode/dms-qcal-calendar
grep -r "qcal-wrapper" *.qml plugin.json README.md || echo "No references found"
grep -r "caldavUrl\|caldavUsername\|caldavPassword" *.qml || echo "No CalDAV creds found"
grep -r "calendars\[.*\]\.host\|modelData\.host" *.qml || echo "No host references found"
grep -r "_lastSyncedCreds\|seedCreds\|syncQcalConfig\|seedProc\|syncProc" *.qml || echo "No sync/seed references found"
grep -r "python3" plugin.json || echo "No python3 in plugin.json"
```

- [ ] **Step 2: Verify khal command syntax**

```bash
# Check that khal list --json works with our field set
khal list today 7d --json start --json end --json title --json calendar --json calendar-color --json uid --json all-day --json location --json description 2>&1 | head -5

# Check that khal at works
khal at now --notstarted --json uid --json start --json title --json location --json all-day 2>&1 | head -5

# Check that khal printcalendars works
khal printcalendars 2>&1 | head -5
```

- [ ] **Step 3: Review the complete CalendarWidget.qml for consistency**

Read through the file and verify:
- All Process `command` arrays reference `khal`, not `python3 qcal-wrapper.py`
- All event property accesses use the new shape (`calendar`, `uid`, not `calendarIndex`, `filename`)
- Date parsing uses space-split, not T-split
- `allDay` conversion uses string comparison `=== "True"`

- [ ] **Step 4: Commit any final fixes**

```bash
git -C /home/timebomb/git/opencode/dms-qcal-calendar add -A
git -C /home/timebomb/git/opencode/dms-qcal-calendar commit -m "chore: final cleanup and verification

Co-Authored-By: Claude <noreply@anthropic.com>"
```
