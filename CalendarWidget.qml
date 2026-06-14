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

    // ── Refresh timer ───────────────────────────────────────────────
    Timer {
        id: refreshTimer
        interval: root.refreshInterval * 60 * 1000
        running: true
        repeat: true
        onTriggered: {
            root.fetchEvents();
            if (root.notificationsEnabled) root.checkNotifications();
        }
    }

    // More frequent notification check (every minute)
    Timer {
        id: notifyTimer
        interval: 60000
        running: root.notificationsEnabled
        repeat: true
        onTriggered: root.checkNotifications()
    }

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

    // ── Check notifications ─────────────────────────────────────────
    function checkNotifications() {
        var now = new Date();
        _notifyWindowStart = now.toISOString();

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

            var notified = {};
            try {
                var saved = pluginService.loadPluginData(pluginId, "_notifiedState", "");
                if (saved) notified = JSON.parse(saved);
            } catch (e) {}

            var cutoffTime = new Date(new Date(root._notifyWindowStart).getTime() - 86400000);
            var cutoff = isNaN(cutoffTime.getTime()) ? "" : cutoffTime.toISOString();
            var pruned = {};
            for (var k in notified) {
                if (!cutoff || notified[k] > cutoff) pruned[k] = notified[k];
            }
            notified = pruned;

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

                            var body = "";
                            if (ev["all-day"] !== "True") {
                                var startParts = ev.start.split(" ");
                                if (startParts.length > 1) body = startParts[1];
                            }
                            if (ev.location) body += (body ? "\n" : "") + ev.location;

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

            pluginService.savePluginData(pluginId, "_notifiedState", JSON.stringify(notified));
        }
    }

    Process {
        id: notifyFireProc
        running: false
        stdout: SplitParser { onRead: data => {} }
    }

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

        var sedCmds = "";

        var escapedTitle = editTitle.replace(/\\/g, "\\\\").replace(/&/g, "\\&");
        sedCmds += "sed -i 's|^SUMMARY:.*|SUMMARY:" + escapedTitle + "|' " + path + "; ";

        if (editAllDay) {
            var sd = formatKhalDate(editStartDate);
            sedCmds += "sed -i 's|^DTSTART[^:]*:.*|DTSTART;VALUE=DATE:" + sd + "|' " + path + "; ";
            var ed = new Date(editStartDate.getTime() + 86400000);
            sedCmds += "sed -i 's|^DTEND[^:]*:.*|DTEND;VALUE=DATE:" + formatKhalDate(ed) + "|' " + path + "; ";
        } else {
            var st = formatKhalDate(editStartDate) + "T" + formatKhalTime(editStartDate).replace(":", "") + "00";
            var et = formatKhalDate(editEndDate) + "T" + formatKhalTime(editEndDate).replace(":", "") + "00";
            sedCmds += "sed -i 's|^DTSTART[^:]*:.*|DTSTART:" + st + "|' " + path + "; ";
            sedCmds += "sed -i 's|^DTEND[^:]*:.*|DTEND:" + et + "|' " + path + "; ";
        }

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

    // ── Helpers ─────────────────────────────────────────────────────
    function nextEventSummary() {
        if (isLoading) return "Cal ...";
        if (hasError) return "Cal \u2013";
        if (events.length === 0) return "No events";
        var ev = events[0];
        var timeStr = formatEventTime(ev);
        var dayPrefix = eventDayPrefix(ev);
        // Truncate title for bar pill
        var maxTitle = 20;
        var title = ev.title.length > maxTitle ? ev.title.substring(0, maxTitle - 2) + "\u2026" : ev.title;
        return dayPrefix + timeStr + " " + title;
    }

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

    function formatEventTime(ev) {
        if (ev.allDay) return "All day";
        var parts = ev.start.split(" ");
        if (parts.length < 2) return "";
        return parts[1].substring(0, 5);
    }

    function formatEventEndTime(ev) {
        if (ev.allDay) return "";
        var parts = ev.end.split(" ");
        if (parts.length < 2) return "";
        return parts[1].substring(0, 5);
    }

    function formatDateHeader(dateStr) {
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

    function eventDateKey(ev) {
        return ev.start.split(" ")[0];
    }

    function groupedEvents() {
        var groups = [];
        var currentDate = "";
        var currentGroup = null;
        for (var i = 0; i < events.length; i++) {
            var dk = eventDateKey(events[i]);
            if (dk !== currentDate) {
                currentDate = dk;
                currentGroup = { date: events[i].start, events: [] };
                groups.push(currentGroup);
            }
            currentGroup.events.push(events[i]);
        }
        return groups;
    }

    function pillCountText() {
        if (isLoading) return "...";
        if (hasError) return "\u2013";
        return "" + eventCount;
    }

    function calendarNameForIndex(idxOrName) {
        if (typeof idxOrName === "string") return idxOrName;
        if (calendars.length > idxOrName) return calendars[idxOrName].name;
        return "Calendar " + idxOrName;
    }

    // ── Horizontal bar pill ─────────────────────────────────────────
    horizontalBarPill: Component {
        Row {
            spacing: Theme.spacingS
            anchors.verticalCenter: parent.verticalCenter

            StyledText {
                text: root.nextEventSummary()
                font.pixelSize: Theme.fontSizeMedium
                color: Theme.surfaceText
                anchors.verticalCenter: parent.verticalCenter
                elide: Text.ElideRight
                maximumLineCount: 1
            }
        }
    }

    // ── Vertical bar pill ───────────────────────────────────────────
    verticalBarPill: Component {
        Column {
            spacing: 1
            anchors.horizontalCenter: parent.horizontalCenter

            StyledText {
                text: root.pillCountText()
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.surfaceText
                anchors.horizontalCenter: parent.horizontalCenter
            }

            StyledText {
                text: "cal"
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.surfaceVariantText
                anchors.horizontalCenter: parent.horizontalCenter
            }
        }
    }

    // ── Popout panel ────────────────────────────────────────────────
    popoutContent: Component {
        Flickable {
            id: popoutFlickable
            implicitHeight: Math.min(contentHeight, 640)
            contentHeight: popoutColumn.implicitHeight
            clip: true
            flickableDirection: Flickable.VerticalFlick

            Column {
                id: popoutColumn
                width: popoutFlickable.width
                spacing: Theme.spacingL
                Component.onCompleted: { root.showAddForm = false; root.showEditForm = false; }

                // ── Header ──────────────────────────────────────────
                Row {
                    width: parent.width

                    Column {
                        spacing: Theme.spacingXS

                        StyledText {
                            text: "Calendar"
                            font.pixelSize: Theme.fontSizeXLarge
                            font.weight: Font.Bold
                            color: Theme.surfaceText
                        }

                        StyledText {
                            text: root.lastUpdated ? ("Updated " + root.lastUpdated) : ""
                            font.pixelSize: Theme.fontSizeSmall
                            color: Theme.surfaceVariantText
                            visible: root.lastUpdated !== ""
                        }
                    }

                    Item { width: Theme.spacingM; height: 1 }

                    // Refresh button
                    Rectangle {
                        width: 28; height: 28
                        radius: Theme.cornerRadius
                        color: mouseRefresh.containsMouse ? Theme.withAlpha(Theme.primary, 0.2) : "transparent"
                        anchors.verticalCenter: parent.verticalCenter

                        DankIcon { anchors.centerIn: parent; name: "refresh"; size: 16; color: Theme.primary }

                        MouseArea {
                            id: mouseRefresh; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: { root.isLoading = true; root.fetchEvents(); root.fetchCalendars(); }
                        }
                    }

                    // Add event button
                    Rectangle {
                        width: 28; height: 28
                        radius: Theme.cornerRadius
                        color: mouseAdd.containsMouse ? Theme.withAlpha(Theme.primary, 0.2) : "transparent"
                        anchors.verticalCenter: parent.verticalCenter

                        StyledText {
                            text: "+"; font.pixelSize: Theme.fontSizeLarge; font.weight: Font.Bold
                            color: Theme.primary; anchors.centerIn: parent
                        }

                        MouseArea {
                            id: mouseAdd; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: { root.showAddForm = !root.showAddForm; root.showEditForm = false; }
                        }
                    }
                }

                // ── Error / loading / empty states ──────────────────────
                StyledText {
                    text: root.errorText
                    font.pixelSize: Theme.fontSizeSmall
                    color: Theme.surfaceVariantText
                    visible: root.hasError
                    width: parent.width
                    wrapMode: Text.WordWrap
                }

                StyledText {
                    text: "Loading events..."
                    font.pixelSize: Theme.fontSizeMedium
                    color: Theme.surfaceVariantText
                    visible: root.isLoading
                }

                StyledText {
                    text: "No upcoming events in the next " + root.lookAheadDays + " days."
                    color: Theme.surfaceVariantText
                    font.pixelSize: Theme.fontSizeMedium
                    visible: !root.isLoading && !root.hasError && root.events.length === 0 && !root.showAddForm
                }

                // ── Add event form ──────────────────────────────────────
                Column {
                    width: parent.width
                    spacing: Theme.spacingS
                    visible: root.showAddForm

                    Row {
                        spacing: Theme.spacingS
                        width: parent.width

                        Rectangle {
                            width: 28; height: 28
                            radius: Theme.cornerRadius
                            color: addBackArea.containsMouse ? Theme.withAlpha(Theme.primary, 0.12) : "transparent"
                            DankIcon { anchors.centerIn: parent; name: "arrow_back"; size: 14; color: Theme.primary }
                            MouseArea {
                                id: addBackArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: root.showAddForm = false
                            }
                        }

                        StyledText {
                            text: "New Event"
                            font.pixelSize: Theme.fontSizeMedium
                            font.weight: Font.Bold
                            color: Theme.surfaceText
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }

                    // Calendar selector
                    Column {
                        width: parent.width
                        spacing: Theme.spacingXS
                        visible: root.calendars.length > 0

                        StyledText {
                            text: "Calendar:"
                            font.pixelSize: Theme.fontSizeSmall
                            color: Theme.surfaceVariantText
                        }

                        Flow {
                            width: parent.width
                            spacing: Theme.spacingS

                            Repeater {
                                model: root.calendars

                                Rectangle {
                                    property bool isReadOnly: modelData.readOnly === true
                                    property bool isSelected: root.addCalendarIdx === index && !isReadOnly

                                    width: calBtnRow.width + Theme.spacingM * 2
                                    height: 30
                                    radius: Theme.cornerRadius
                                    color: isSelected
                                    ? Theme.withAlpha(Theme.primary, 0.25)
                                    : Theme.surfaceContainerHigh
                                    border.width: isSelected ? 1 : 0
                                    border.color: Theme.primary
                                    opacity: isReadOnly ? 0.5 : 1.0

                                    Row {
                                        id: calBtnRow
                                        anchors.centerIn: parent
                                        spacing: Theme.spacingXS

                                        DankIcon {
                                            name: "lock"
                                            size: 12
                                            color: Theme.surfaceVariantText
                                            visible: isReadOnly
                                            anchors.verticalCenter: parent.verticalCenter
                                        }

                                        StyledText {
                                            text: modelData.name || ("Calendar " + index)
                                            font.pixelSize: Theme.fontSizeSmall
                                            font.weight: isSelected ? Font.Medium : Font.Normal
                                            color: isSelected ? Theme.primary : Theme.surfaceText
                                            anchors.verticalCenter: parent.verticalCenter
                                        }
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: isReadOnly ? Qt.ArrowCursor : Qt.PointingHandCursor
                                        onClicked: {
                                            if (!isReadOnly) {
                                                root.addCalendarIdx = index;
                                                root.addError = "";
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Title
                    TextInput {
                        width: parent.width
                        height: 32
                        text: root.addTitle
                        color: Theme.surfaceText
                        font.pixelSize: Theme.fontSizeMedium
                        clip: true
                        onTextChanged: root.addTitle = text

                        Rectangle {
                            anchors.fill: parent
                            color: "transparent"
                            border.width: 1
                            border.color: Theme.withAlpha(Theme.surfaceText, 0.3)
                            radius: Theme.cornerRadius
                            z: -1
                        }

                        Text {
                            text: "Event title"
                            color: Theme.withAlpha(Theme.surfaceText, 0.3)
                            font.pixelSize: Theme.fontSizeMedium
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.left: parent.left
                            anchors.leftMargin: Theme.spacingS
                            visible: root.addTitle === ""
                        }

                        leftPadding: Theme.spacingS
                        verticalAlignment: TextInput.AlignVCenter
                    }

                    // Location
                    TextInput {
                        width: parent.width
                        height: 32
                        text: root.addLocation
                        color: Theme.surfaceText
                        font.pixelSize: Theme.fontSizeMedium
                        clip: true
                        onTextChanged: root.addLocation = text

                        Rectangle {
                            anchors.fill: parent
                            color: "transparent"
                            border.width: 1
                            border.color: Theme.withAlpha(Theme.surfaceText, 0.3)
                            radius: Theme.cornerRadius
                            z: -1
                        }

                        Text {
                            text: "Location (optional)"
                            color: Theme.withAlpha(Theme.surfaceText, 0.3)
                            font.pixelSize: Theme.fontSizeMedium
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.left: parent.left
                            anchors.leftMargin: Theme.spacingS
                            visible: root.addLocation === ""
                        }

                        leftPadding: Theme.spacingS
                        verticalAlignment: TextInput.AlignVCenter
                    }

                    // ── Calendar grid date picker ──────────────────────
                    Column {
                        width: parent.width
                        spacing: Theme.spacingXS

                        // Month/year navigation header
                        Row {
                            width: parent.width
                            height: 28

                            Rectangle {
                                width: 28; height: 28
                                radius: Theme.cornerRadius
                                color: prevMonthArea.containsMouse ? Theme.withAlpha(Theme.primary, 0.12) : "transparent"

                                DankIcon {
                                    anchors.centerIn: parent
                                    name: "chevron_left"
                                    size: 14
                                    color: Theme.primary
                                }

                                MouseArea {
                                    id: prevMonthArea
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        var d = new Date(root.addStartDate);
                                        d.setMonth(d.getMonth() - 1);
                                        root.addStartDate = d;
                                    }
                                }
                            }

                            StyledText {
                                width: parent.width - 56
                                height: 28
                                text: root.addStartDate.toLocaleDateString(Qt.locale(), "MMMM yyyy")
                                font.pixelSize: Theme.fontSizeMedium
                                font.weight: Font.Medium
                                color: Theme.surfaceText
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                            }

                            Rectangle {
                                width: 28; height: 28
                                radius: Theme.cornerRadius
                                color: nextMonthArea.containsMouse ? Theme.withAlpha(Theme.primary, 0.12) : "transparent"

                                DankIcon {
                                    anchors.centerIn: parent
                                    name: "chevron_right"
                                    size: 14
                                    color: Theme.primary
                                }

                                MouseArea {
                                    id: nextMonthArea
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        var d = new Date(root.addStartDate);
                                        d.setMonth(d.getMonth() + 1);
                                        root.addStartDate = d;
                                    }
                                }
                            }
                        }

                        // Day-of-week headers
                        Row {
                            width: parent.width
                            height: 18

                            Repeater {
                                model: {
                                    var days = [];
                                    var loc = Qt.locale();
                                    var qtFirst = loc.firstDayOfWeek;
                                    for (var i = 0; i < 7; ++i) {
                                        var qtDay = ((qtFirst - 1 + i) % 7) + 1;
                                        days.push(loc.dayName(qtDay, Locale.ShortFormat));
                                    }
                                    return days;
                                }

                                Rectangle {
                                    width: parent.width / 7
                                    height: 18
                                    color: "transparent"

                                    StyledText {
                                        anchors.centerIn: parent
                                        text: modelData
                                        font.pixelSize: 10
                                        color: Theme.withAlpha(Theme.surfaceText, 0.6)
                                        font.weight: Font.Medium
                                    }
                                }
                            }
                        }

                        // 6x7 calendar grid
                        Grid {
                            id: datePickerGrid
                            width: parent.width
                            columns: 7
                            rows: 6

                            property int displayMonth: root.addStartDate.getMonth()
                            property int displayYear: root.addStartDate.getFullYear()

                            property date firstDay: {
                                var firstOfMonth = new Date(displayYear, displayMonth, 1);
                                var loc = Qt.locale();
                                var jsFirst = (loc.firstDayOfWeek) % 7;
                                var dow = firstOfMonth.getDay();
                                var diff = (dow - jsFirst + 7) % 7;
                                var d = new Date(firstOfMonth);
                                d.setDate(d.getDate() - diff);
                                return d;
                            }

                            Repeater {
                                model: 42

                                Rectangle {
                                    property date dayDate: {
                                        var d = new Date(datePickerGrid.firstDay);
                                        d.setDate(d.getDate() + index);
                                        return d;
                                    }
                                    property bool isCurrentMonth: dayDate.getMonth() === datePickerGrid.displayMonth
                                    property bool isToday: dayDate.toDateString() === new Date().toDateString()
                                    property bool isSelected: dayDate.toDateString() === root.addStartDate.toDateString()

                                    width: datePickerGrid.width / 7
                                    height: 28
                                    color: "transparent"

                                    Rectangle {
                                        anchors.centerIn: parent
                                        width: 24; height: 24
                                        radius: 12
                                        color: isSelected ? Theme.primary
                                        : isToday ? Theme.withAlpha(Theme.primary, 0.12)
                                        : dayClickArea.containsMouse ? Theme.withAlpha(Theme.primary, 0.08)
                                        : "transparent"

                                        StyledText {
                                            anchors.centerIn: parent
                                            text: dayDate.getDate()
                                            font.pixelSize: 11
                                            color: isSelected ? "#ffffff"
                                            : isToday ? Theme.primary
                                            : isCurrentMonth ? Theme.surfaceText
                                            : Theme.withAlpha(Theme.surfaceText, 0.35)
                                            font.weight: (isToday || isSelected) ? Font.Medium : Font.Normal
                                        }
                                    }

                                    MouseArea {
                                        id: dayClickArea
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            var d = new Date(dayDate);
                                            // Preserve the time from the current start date
                                            d.setHours(root.addStartDate.getHours());
                                            d.setMinutes(root.addStartDate.getMinutes());
                                            root.addStartDate = d;
                                            // Also update end date to same day
                                            var e = new Date(root.addEndDate);
                                            e.setFullYear(d.getFullYear());
                                            e.setMonth(d.getMonth());
                                            e.setDate(d.getDate());
                                            root.addEndDate = e;
                                        }
                                    }
                                }
                            }
                        }

                        // All-day toggle
                        Row {
                            spacing: Theme.spacingS
                            anchors.horizontalCenter: parent.horizontalCenter

                            Rectangle {
                                width: alldayLabel.width + Theme.spacingM * 2
                                height: 28
                                radius: Theme.cornerRadius
                                color: root.addAllDay
                                ? Theme.withAlpha(Theme.primary, 0.2)
                                : Theme.surfaceContainerHigh

                                StyledText {
                                    id: alldayLabel
                                    text: "All day"
                                    font.pixelSize: Theme.fontSizeSmall
                                    color: root.addAllDay ? Theme.primary : Theme.surfaceVariantText
                                    anchors.centerIn: parent
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.addAllDay = !root.addAllDay
                                }
                            }
                        }
                    }

                    // Start/End time picker with editable fields
                    Row {
                        spacing: Theme.spacingXS
                        anchors.horizontalCenter: parent.horizontalCenter
                        visible: !root.addAllDay

                        property string startHH: ("0" + root.addStartDate.getHours()).slice(-2)
                        property string startMM: ("0" + root.addStartDate.getMinutes()).slice(-2)
                        property string endHH: ("0" + root.addEndDate.getHours()).slice(-2)
                        property string endMM: ("0" + root.addEndDate.getMinutes()).slice(-2)

                        // Reusable helper: clamp + apply typed value
                        function applyTime(target, field, text) {
                            var val = parseInt(text);
                            if (isNaN(val)) return;
                            var d = new Date(target === "start" ? root.addStartDate : root.addEndDate);
                            if (field === "h") d.setHours(Math.max(0, Math.min(23, val)));
                            else d.setMinutes(Math.max(0, Math.min(59, val)));
                            if (target === "start") root.addStartDate = d;
                            else root.addEndDate = d;
                        }

                        StyledText {
                            text: "Start"
                            font.pixelSize: Theme.fontSizeSmall
                            color: Theme.surfaceVariantText
                            anchors.verticalCenter: parent.verticalCenter
                        }

                        // Start hour
                        Column {
                            spacing: 2
                            DankActionButton {
                                anchors.horizontalCenter: parent.horizontalCenter
                                iconName: "keyboard_arrow_up"; iconSize: 12; buttonSize: 20
                                iconColor: Theme.withAlpha(Theme.surfaceText, 0.5)
                                onClicked: root.addStartDate = new Date(root.addStartDate.getTime() + 3600000)
                            }
                            TextInput {
                                id: startHourInput
                                width: 28; height: 20
                                horizontalAlignment: TextInput.AlignHCenter
                                verticalAlignment: TextInput.AlignVCenter
                                text: parent.parent.startHH
                                font.pixelSize: Theme.fontSizeSmall
                                font.family: "monospace"
                                color: Theme.surfaceText
                                maximumLength: 2
                                inputMethodHints: Qt.ImhDigitsOnly
                                selectByMouse: true
                                validator: IntValidator { bottom: 0; top: 23 }
                                onEditingFinished: parent.parent.applyTime("start", "h", text)
                                onActiveFocusChanged: if (activeFocus) selectAll()
                                Keys.onTabPressed: startMinInput.forceActiveFocus()
                                onTextChanged: if (activeFocus && text.length === 2) startMinInput.forceActiveFocus()
                            }
                            DankActionButton {
                                anchors.horizontalCenter: parent.horizontalCenter
                                iconName: "keyboard_arrow_down"; iconSize: 12; buttonSize: 20
                                iconColor: Theme.withAlpha(Theme.surfaceText, 0.5)
                                onClicked: root.addStartDate = new Date(root.addStartDate.getTime() - 3600000)
                            }
                        }

                        StyledText {
                            text: ":"
                            font.pixelSize: Theme.fontSizeSmall
                            color: Theme.surfaceText
                            anchors.verticalCenter: parent.verticalCenter
                        }

                        // Start minute
                        Column {
                            spacing: 2
                            DankActionButton {
                                anchors.horizontalCenter: parent.horizontalCenter
                                iconName: "keyboard_arrow_up"; iconSize: 12; buttonSize: 20
                                iconColor: Theme.withAlpha(Theme.surfaceText, 0.5)
                                onClicked: root.addStartDate = new Date(root.addStartDate.getTime() + 300000)
                            }
                            TextInput {
                                id: startMinInput
                                width: 28; height: 20
                                horizontalAlignment: TextInput.AlignHCenter
                                verticalAlignment: TextInput.AlignVCenter
                                text: parent.parent.startMM
                                font.pixelSize: Theme.fontSizeSmall
                                font.family: "monospace"
                                color: Theme.surfaceText
                                maximumLength: 2
                                inputMethodHints: Qt.ImhDigitsOnly
                                selectByMouse: true
                                validator: IntValidator { bottom: 0; top: 59 }
                                onEditingFinished: parent.parent.applyTime("start", "m", text)
                                onActiveFocusChanged: if (activeFocus) selectAll()
                                Keys.onTabPressed: endHourInput.forceActiveFocus()
                                onTextChanged: if (activeFocus && text.length === 2) endHourInput.forceActiveFocus()
                            }
                            DankActionButton {
                                anchors.horizontalCenter: parent.horizontalCenter
                                iconName: "keyboard_arrow_down"; iconSize: 12; buttonSize: 20
                                iconColor: Theme.withAlpha(Theme.surfaceText, 0.5)
                                onClicked: root.addStartDate = new Date(root.addStartDate.getTime() - 300000)
                            }
                        }

                        Item { width: Theme.spacingS; height: 1 }

                        StyledText {
                            text: "End"
                            font.pixelSize: Theme.fontSizeSmall
                            color: Theme.surfaceVariantText
                            anchors.verticalCenter: parent.verticalCenter
                        }

                        // End hour
                        Column {
                            spacing: 2
                            DankActionButton {
                                anchors.horizontalCenter: parent.horizontalCenter
                                iconName: "keyboard_arrow_up"; iconSize: 12; buttonSize: 20
                                iconColor: Theme.withAlpha(Theme.surfaceText, 0.5)
                                onClicked: root.addEndDate = new Date(root.addEndDate.getTime() + 3600000)
                            }
                            TextInput {
                                id: endHourInput
                                width: 28; height: 20
                                horizontalAlignment: TextInput.AlignHCenter
                                verticalAlignment: TextInput.AlignVCenter
                                text: parent.parent.endHH
                                font.pixelSize: Theme.fontSizeSmall
                                font.family: "monospace"
                                color: Theme.surfaceText
                                maximumLength: 2
                                inputMethodHints: Qt.ImhDigitsOnly
                                selectByMouse: true
                                validator: IntValidator { bottom: 0; top: 23 }
                                onEditingFinished: parent.parent.applyTime("end", "h", text)
                                onActiveFocusChanged: if (activeFocus) selectAll()
                                Keys.onTabPressed: endMinInput.forceActiveFocus()
                                onTextChanged: if (activeFocus && text.length === 2) endMinInput.forceActiveFocus()
                            }
                            DankActionButton {
                                anchors.horizontalCenter: parent.horizontalCenter
                                iconName: "keyboard_arrow_down"; iconSize: 12; buttonSize: 20
                                iconColor: Theme.withAlpha(Theme.surfaceText, 0.5)
                                onClicked: root.addEndDate = new Date(root.addEndDate.getTime() - 3600000)
                            }
                        }

                        StyledText {
                            text: ":"
                            font.pixelSize: Theme.fontSizeSmall
                            color: Theme.surfaceText
                            anchors.verticalCenter: parent.verticalCenter
                        }

                        // End minute
                        Column {
                            spacing: 2
                            DankActionButton {
                                anchors.horizontalCenter: parent.horizontalCenter
                                iconName: "keyboard_arrow_up"; iconSize: 12; buttonSize: 20
                                iconColor: Theme.withAlpha(Theme.surfaceText, 0.5)
                                onClicked: root.addEndDate = new Date(root.addEndDate.getTime() + 300000)
                            }
                            TextInput {
                                id: endMinInput
                                width: 28; height: 20
                                horizontalAlignment: TextInput.AlignHCenter
                                verticalAlignment: TextInput.AlignVCenter
                                text: parent.parent.endMM
                                font.pixelSize: Theme.fontSizeSmall
                                font.family: "monospace"
                                color: Theme.surfaceText
                                maximumLength: 2
                                inputMethodHints: Qt.ImhDigitsOnly
                                selectByMouse: true
                                validator: IntValidator { bottom: 0; top: 59 }
                                onEditingFinished: parent.parent.applyTime("end", "m", text)
                                onActiveFocusChanged: if (activeFocus) selectAll()
                                Keys.onTabPressed: event.accepted = true
                            }
                            DankActionButton {
                                anchors.horizontalCenter: parent.horizontalCenter
                                iconName: "keyboard_arrow_down"; iconSize: 12; buttonSize: 20
                                iconColor: Theme.withAlpha(Theme.surfaceText, 0.5)
                                onClicked: root.addEndDate = new Date(root.addEndDate.getTime() - 300000)
                            }
                        }
                    }

                    // Add error message
                    StyledText {
                        text: root.addError
                        font.pixelSize: Theme.fontSizeSmall
                        color: "#ff6b6b"
                        visible: root.addError !== ""
                        width: parent.width
                        wrapMode: Text.WordWrap
                    }

                    // Submit button
                    Rectangle {
                        width: 80
                        height: 32
                        radius: Theme.cornerRadius
                        color: mouseSubmit.containsMouse ? Theme.withAlpha(Theme.primary, 0.3) : Theme.primary

                        StyledText {
                            text: "Add"
                            font.pixelSize: Theme.fontSizeMedium
                            font.weight: Font.Medium
                            color: "#ffffff"
                            anchors.centerIn: parent
                        }

                        MouseArea {
                            id: mouseSubmit
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.addEvent()
                        }
                    }
                }

                // ── Edit event form ───────────────────────────────────────
                Column {
                    width: parent.width
                    spacing: Theme.spacingS
                    visible: root.showEditForm && root.editEvent !== null

                    // Header with back button
                    Row {
                        spacing: Theme.spacingS
                        width: parent.width

                        Rectangle {
                            width: 28; height: 28
                            radius: Theme.cornerRadius
                            color: editBackArea.containsMouse ? Theme.withAlpha(Theme.primary, 0.12) : "transparent"

                            DankIcon {
                                anchors.centerIn: parent
                                name: "arrow_back"
                                size: 14
                                color: Theme.primary
                            }

                            MouseArea {
                                id: editBackArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: { root.showEditForm = false; root.editEvent = null; }
                            }
                        }

                        StyledText {
                            text: "Edit Event"
                            font.pixelSize: Theme.fontSizeMedium
                            font.weight: Font.Bold
                            color: Theme.surfaceText
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }

                    // Calendar name (read-only display)
                    StyledText {
                        text: root.editEvent ? root.editEvent.calendar : ""
                        font.pixelSize: Theme.fontSizeSmall
                        color: Theme.surfaceVariantText
                    }

                    // Title
                    TextInput {
                        width: parent.width
                        height: 32
                        text: root.editTitle
                        color: Theme.surfaceText
                        font.pixelSize: Theme.fontSizeMedium
                        clip: true
                        onTextChanged: root.editTitle = text

                        Rectangle {
                            anchors.fill: parent
                            color: "transparent"
                            border.width: 1
                            border.color: Theme.withAlpha(Theme.surfaceText, 0.3)
                            radius: Theme.cornerRadius
                            z: -1
                        }

                        leftPadding: Theme.spacingS
                        verticalAlignment: TextInput.AlignVCenter
                    }

                    // Location
                    TextInput {
                        width: parent.width
                        height: 32
                        text: root.editLocation
                        color: Theme.surfaceText
                        font.pixelSize: Theme.fontSizeMedium
                        clip: true
                        onTextChanged: root.editLocation = text

                        Rectangle {
                            anchors.fill: parent
                            color: "transparent"
                            border.width: 1
                            border.color: Theme.withAlpha(Theme.surfaceText, 0.3)
                            radius: Theme.cornerRadius
                            z: -1
                        }

                        Text {
                            text: "Location (optional)"
                            color: Theme.withAlpha(Theme.surfaceText, 0.3)
                            font.pixelSize: Theme.fontSizeMedium
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.left: parent.left
                            anchors.leftMargin: Theme.spacingS
                            visible: root.editLocation === ""
                        }

                        leftPadding: Theme.spacingS
                        verticalAlignment: TextInput.AlignVCenter
                    }

                    // Calendar grid for edit
                    Column {
                        width: parent.width
                        spacing: Theme.spacingXS

                        Row {
                            width: parent.width
                            height: 28

                            Rectangle {
                                width: 28; height: 28
                                radius: Theme.cornerRadius
                                color: editPrevMonth.containsMouse ? Theme.withAlpha(Theme.primary, 0.12) : "transparent"
                                DankIcon { anchors.centerIn: parent; name: "chevron_left"; size: 14; color: Theme.primary }
                                MouseArea {
                                    id: editPrevMonth; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: { var d = new Date(root.editStartDate); d.setMonth(d.getMonth() - 1); root.editStartDate = d; }
                                }
                            }

                            StyledText {
                                width: parent.width - 56; height: 28
                                text: root.editStartDate.toLocaleDateString(Qt.locale(), "MMMM yyyy")
                                font.pixelSize: Theme.fontSizeMedium; font.weight: Font.Medium
                                color: Theme.surfaceText
                                horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
                            }

                            Rectangle {
                                width: 28; height: 28
                                radius: Theme.cornerRadius
                                color: editNextMonth.containsMouse ? Theme.withAlpha(Theme.primary, 0.12) : "transparent"
                                DankIcon { anchors.centerIn: parent; name: "chevron_right"; size: 14; color: Theme.primary }
                                MouseArea {
                                    id: editNextMonth; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: { var d = new Date(root.editStartDate); d.setMonth(d.getMonth() + 1); root.editStartDate = d; }
                                }
                            }
                        }

                        Row {
                            width: parent.width; height: 18
                            Repeater {
                                model: {
                                    var days = []; var loc = Qt.locale(); var qtFirst = loc.firstDayOfWeek;
                                    for (var i = 0; i < 7; ++i) { var qtDay = ((qtFirst - 1 + i) % 7) + 1; days.push(loc.dayName(qtDay, Locale.ShortFormat)); }
                                    return days;
                                }
                                Rectangle {
                                    width: parent.width / 7; height: 18; color: "transparent"
                                    StyledText { anchors.centerIn: parent; text: modelData; font.pixelSize: 10; color: Theme.withAlpha(Theme.surfaceText, 0.6); font.weight: Font.Medium }
                                }
                            }
                        }

                        Grid {
                            id: editDateGrid
                            width: parent.width; columns: 7; rows: 6

                            property int displayMonth: root.editStartDate.getMonth()
                            property int displayYear: root.editStartDate.getFullYear()
                            property date firstDay: {
                                var firstOfMonth = new Date(displayYear, displayMonth, 1);
                                var jsFirst = (Qt.locale().firstDayOfWeek) % 7;
                                var dow = firstOfMonth.getDay();
                                var diff = (dow - jsFirst + 7) % 7;
                                var d = new Date(firstOfMonth); d.setDate(d.getDate() - diff); return d;
                            }

                            Repeater {
                                model: 42
                                Rectangle {
                                    property date dayDate: { var d = new Date(editDateGrid.firstDay); d.setDate(d.getDate() + index); return d; }
                                    property bool isCurrentMonth: dayDate.getMonth() === editDateGrid.displayMonth
                                    property bool isToday: dayDate.toDateString() === new Date().toDateString()
                                    property bool isSelected: dayDate.toDateString() === root.editStartDate.toDateString()

                                    width: editDateGrid.width / 7; height: 28; color: "transparent"

                                    Rectangle {
                                        anchors.centerIn: parent; width: 24; height: 24; radius: 12
                                        color: isSelected ? Theme.primary : isToday ? Theme.withAlpha(Theme.primary, 0.12) : editDayArea.containsMouse ? Theme.withAlpha(Theme.primary, 0.08) : "transparent"
                                        StyledText {
                                            anchors.centerIn: parent; text: dayDate.getDate(); font.pixelSize: 11
                                            color: isSelected ? "#ffffff" : isToday ? Theme.primary : isCurrentMonth ? Theme.surfaceText : Theme.withAlpha(Theme.surfaceText, 0.35)
                                            font.weight: (isToday || isSelected) ? Font.Medium : Font.Normal
                                        }
                                    }
                                    MouseArea {
                                        id: editDayArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            var d = new Date(dayDate);
                                            d.setHours(root.editStartDate.getHours()); d.setMinutes(root.editStartDate.getMinutes());
                                            root.editStartDate = d;
                                            var e = new Date(root.editEndDate);
                                            e.setFullYear(d.getFullYear()); e.setMonth(d.getMonth()); e.setDate(d.getDate());
                                            root.editEndDate = e;
                                        }
                                    }
                                }
                            }
                        }

                        // All-day toggle
                        Row {
                            spacing: Theme.spacingS
                            anchors.horizontalCenter: parent.horizontalCenter
                            Rectangle {
                                width: editAlldayLabel.width + Theme.spacingM * 2; height: 28
                                radius: Theme.cornerRadius
                                color: root.editAllDay ? Theme.withAlpha(Theme.primary, 0.2) : Theme.surfaceContainerHigh
                                StyledText { id: editAlldayLabel; text: "All day"; font.pixelSize: Theme.fontSizeSmall; color: root.editAllDay ? Theme.primary : Theme.surfaceVariantText; anchors.centerIn: parent }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.editAllDay = !root.editAllDay }
                            }
                        }
                    }

                    // Edit time pickers
                    Row {
                        spacing: Theme.spacingXS
                        anchors.horizontalCenter: parent.horizontalCenter
                        visible: !root.editAllDay

                        property string startHH: ("0" + root.editStartDate.getHours()).slice(-2)
                        property string startMM: ("0" + root.editStartDate.getMinutes()).slice(-2)
                        property string endHH: ("0" + root.editEndDate.getHours()).slice(-2)
                        property string endMM: ("0" + root.editEndDate.getMinutes()).slice(-2)

                        function applyTime(target, field, text) {
                            var val = parseInt(text);
                            if (isNaN(val)) return;
                            var d = new Date(target === "start" ? root.editStartDate : root.editEndDate);
                            if (field === "h") d.setHours(Math.max(0, Math.min(23, val)));
                            else d.setMinutes(Math.max(0, Math.min(59, val)));
                            if (target === "start") root.editStartDate = d;
                            else root.editEndDate = d;
                        }

                        StyledText { text: "Start"; font.pixelSize: Theme.fontSizeSmall; color: Theme.surfaceVariantText; anchors.verticalCenter: parent.verticalCenter }

                        Column {
                            spacing: 2
                            DankActionButton { anchors.horizontalCenter: parent.horizontalCenter; iconName: "keyboard_arrow_up"; iconSize: 12; buttonSize: 20; iconColor: Theme.withAlpha(Theme.surfaceText, 0.5); onClicked: root.editStartDate = new Date(root.editStartDate.getTime() + 3600000) }
                            TextInput {
                                id: editStartHourInput
                                width: 28; height: 20; horizontalAlignment: TextInput.AlignHCenter; verticalAlignment: TextInput.AlignVCenter
                                text: parent.parent.startHH; font.pixelSize: Theme.fontSizeSmall; font.family: "monospace"; color: Theme.surfaceText
                                maximumLength: 2; inputMethodHints: Qt.ImhDigitsOnly; selectByMouse: true
                                validator: IntValidator { bottom: 0; top: 23 }
                                onEditingFinished: parent.parent.applyTime("start", "h", text)
                                onActiveFocusChanged: if (activeFocus) selectAll()
                                Keys.onTabPressed: editStartMinInput.forceActiveFocus()
                                onTextChanged: if (activeFocus && text.length === 2) editStartMinInput.forceActiveFocus()
                            }
                            DankActionButton { anchors.horizontalCenter: parent.horizontalCenter; iconName: "keyboard_arrow_down"; iconSize: 12; buttonSize: 20; iconColor: Theme.withAlpha(Theme.surfaceText, 0.5); onClicked: root.editStartDate = new Date(root.editStartDate.getTime() - 3600000) }
                        }

                        StyledText { text: ":"; font.pixelSize: Theme.fontSizeSmall; color: Theme.surfaceText; anchors.verticalCenter: parent.verticalCenter }

                        Column {
                            spacing: 2
                            DankActionButton { anchors.horizontalCenter: parent.horizontalCenter; iconName: "keyboard_arrow_up"; iconSize: 12; buttonSize: 20; iconColor: Theme.withAlpha(Theme.surfaceText, 0.5); onClicked: root.editStartDate = new Date(root.editStartDate.getTime() + 300000) }
                            TextInput {
                                id: editStartMinInput
                                width: 28; height: 20; horizontalAlignment: TextInput.AlignHCenter; verticalAlignment: TextInput.AlignVCenter
                                text: parent.parent.startMM; font.pixelSize: Theme.fontSizeSmall; font.family: "monospace"; color: Theme.surfaceText
                                maximumLength: 2; inputMethodHints: Qt.ImhDigitsOnly; selectByMouse: true
                                validator: IntValidator { bottom: 0; top: 59 }
                                onEditingFinished: parent.parent.applyTime("start", "m", text)
                                onActiveFocusChanged: if (activeFocus) selectAll()
                                Keys.onTabPressed: editEndHourInput.forceActiveFocus()
                                onTextChanged: if (activeFocus && text.length === 2) editEndHourInput.forceActiveFocus()
                            }
                            DankActionButton { anchors.horizontalCenter: parent.horizontalCenter; iconName: "keyboard_arrow_down"; iconSize: 12; buttonSize: 20; iconColor: Theme.withAlpha(Theme.surfaceText, 0.5); onClicked: root.editStartDate = new Date(root.editStartDate.getTime() - 300000) }
                        }

                        Item { width: Theme.spacingS; height: 1 }

                        StyledText { text: "End"; font.pixelSize: Theme.fontSizeSmall; color: Theme.surfaceVariantText; anchors.verticalCenter: parent.verticalCenter }

                        Column {
                            spacing: 2
                            DankActionButton { anchors.horizontalCenter: parent.horizontalCenter; iconName: "keyboard_arrow_up"; iconSize: 12; buttonSize: 20; iconColor: Theme.withAlpha(Theme.surfaceText, 0.5); onClicked: root.editEndDate = new Date(root.editEndDate.getTime() + 3600000) }
                            TextInput {
                                id: editEndHourInput
                                width: 28; height: 20; horizontalAlignment: TextInput.AlignHCenter; verticalAlignment: TextInput.AlignVCenter
                                text: parent.parent.endHH; font.pixelSize: Theme.fontSizeSmall; font.family: "monospace"; color: Theme.surfaceText
                                maximumLength: 2; inputMethodHints: Qt.ImhDigitsOnly; selectByMouse: true
                                validator: IntValidator { bottom: 0; top: 23 }
                                onEditingFinished: parent.parent.applyTime("end", "h", text)
                                onActiveFocusChanged: if (activeFocus) selectAll()
                                Keys.onTabPressed: editEndMinInput.forceActiveFocus()
                                onTextChanged: if (activeFocus && text.length === 2) editEndMinInput.forceActiveFocus()
                            }
                            DankActionButton { anchors.horizontalCenter: parent.horizontalCenter; iconName: "keyboard_arrow_down"; iconSize: 12; buttonSize: 20; iconColor: Theme.withAlpha(Theme.surfaceText, 0.5); onClicked: root.editEndDate = new Date(root.editEndDate.getTime() - 3600000) }
                        }

                        StyledText { text: ":"; font.pixelSize: Theme.fontSizeSmall; color: Theme.surfaceText; anchors.verticalCenter: parent.verticalCenter }

                        Column {
                            spacing: 2
                            DankActionButton { anchors.horizontalCenter: parent.horizontalCenter; iconName: "keyboard_arrow_up"; iconSize: 12; buttonSize: 20; iconColor: Theme.withAlpha(Theme.surfaceText, 0.5); onClicked: root.editEndDate = new Date(root.editEndDate.getTime() + 300000) }
                            TextInput {
                                id: editEndMinInput
                                width: 28; height: 20; horizontalAlignment: TextInput.AlignHCenter; verticalAlignment: TextInput.AlignVCenter
                                text: parent.parent.endMM; font.pixelSize: Theme.fontSizeSmall; font.family: "monospace"; color: Theme.surfaceText
                                maximumLength: 2; inputMethodHints: Qt.ImhDigitsOnly; selectByMouse: true
                                validator: IntValidator { bottom: 0; top: 59 }
                                onEditingFinished: parent.parent.applyTime("end", "m", text)
                                onActiveFocusChanged: if (activeFocus) selectAll()
                                Keys.onTabPressed: event.accepted = true
                            }
                            DankActionButton { anchors.horizontalCenter: parent.horizontalCenter; iconName: "keyboard_arrow_down"; iconSize: 12; buttonSize: 20; iconColor: Theme.withAlpha(Theme.surfaceText, 0.5); onClicked: root.editEndDate = new Date(root.editEndDate.getTime() - 300000) }
                        }
                    }

                    // Edit error message
                    StyledText {
                        text: root.editError
                        font.pixelSize: Theme.fontSizeSmall
                        color: "#ff6b6b"
                        visible: root.editError !== ""
                        width: parent.width
                        wrapMode: Text.WordWrap
                    }

                    // Save and Delete buttons
                    Row {
                        spacing: Theme.spacingM

                        Rectangle {
                            width: 80; height: 32
                            radius: Theme.cornerRadius
                            color: mouseSave.containsMouse ? Theme.withAlpha(Theme.primary, 0.3) : Theme.primary
                            StyledText { text: "Save"; font.pixelSize: Theme.fontSizeMedium; font.weight: Font.Medium; color: "#ffffff"; anchors.centerIn: parent }
                            MouseArea { id: mouseSave; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.saveEdit() }
                        }

                        Rectangle {
                            width: 80; height: 32
                            radius: Theme.cornerRadius
                            color: mouseDelete.containsMouse ? Theme.withAlpha("#ff6b6b", 0.3) : Theme.withAlpha("#ff6b6b", 0.15)
                            StyledText { text: "Delete"; font.pixelSize: Theme.fontSizeMedium; font.weight: Font.Medium; color: "#ff6b6b"; anchors.centerIn: parent }
                            MouseArea { id: mouseDelete; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.deleteEvent() }
                        }
                    }
                }

                // ── Grouped events ──────────────────────────────────────
                Column {
                    width: parent.width
                    spacing: Theme.spacingM
                    visible: !root.isLoading && !root.hasError && root.events.length > 0 && !root.showEditForm

                    Repeater {
                        model: root.groupedEvents()

                        Column {
                            width: parent.width
                            spacing: Theme.spacingS

                            StyledText {
                                text: root.formatDateHeader(modelData.date)
                                font.pixelSize: Theme.fontSizeMedium
                                font.weight: Font.Bold
                                color: Theme.primary
                            }

                            Repeater {
                                model: modelData.events

                                StyledRect {
                                    width: parent.width
                                    height: eventCol.height + Theme.spacingM * 2
                                    radius: Theme.cornerRadius
                                    color: eventClickArea.containsMouse
                                    ? Theme.withAlpha(Theme.primary, 0.12)
                                    : Theme.surfaceContainerHigh

                                    Column {
                                        id: eventCol
                                        anchors.left: parent.left
                                        anchors.leftMargin: Theme.spacingM
                                        anchors.right: parent.right
                                        anchors.rightMargin: Theme.spacingM
                                        anchors.verticalCenter: parent.verticalCenter
                                        spacing: Theme.spacingXS

                                        StyledText {
                                            text: modelData.title
                                            color: Theme.surfaceText
                                            font.pixelSize: Theme.fontSizeMedium
                                            font.weight: Font.Medium
                                            width: parent.width
                                            elide: Text.ElideRight
                                        }

                                        StyledText {
                                            text: {
                                                if (modelData.allDay) return "All day";
                                                var start = root.formatEventTime(modelData);
                                                var end = root.formatEventEndTime(modelData);
                                                return end ? (start + " \u2013 " + end) : start;
                                            }
                                            color: Theme.surfaceVariantText
                                            font.pixelSize: Theme.fontSizeSmall
                                        }

                                        StyledText {
                                            text: modelData.location
                                            color: Theme.surfaceVariantText
                                            font.pixelSize: Theme.fontSizeSmall
                                            visible: root.showLocation && (modelData.location || "") !== ""
                                            width: parent.width
                                            elide: Text.ElideRight
                                        }

                                        StyledText {
                                            text: root.calendarNameForIndex(modelData.calendar)
                                            color: Theme.surfaceVariantText
                                            font.pixelSize: Theme.fontSizeSmall
                                            visible: root.showCalendarName && root.calendarNameForIndex(modelData.calendar) !== ""
                                            width: parent.width
                                            elide: Text.ElideRight
                                        }
                                    }

                                    MouseArea {
                                        id: eventClickArea
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                                        cursorShape: modelData.uid ? Qt.PointingHandCursor : Qt.ArrowCursor
                                        onClicked: {
                                            if (modelData.uid) root.openEditForm(modelData);
                                        }
                                        onPressed: mouse => {
                                            if (mouse.button !== Qt.MiddleButton) return;
                                            mouse.accepted = true;
                                            var urls = [];
                                            var desc = modelData.description || "";
                                            var loc = modelData.location || "";
                                            var re = /https?:\/\/[^\s<>"]+[^\s<>".,;:!?)]/g;
                                            var m;
                                            while ((m = re.exec(desc)) !== null) urls.push(m[0]);
                                            re.lastIndex = 0;
                                            while ((m = re.exec(loc)) !== null) urls.push(m[0]);
                                            for (var i = 0; i < urls.length; i++) {
                                                Quickshell.execDetached(["xdg-open", urls[i]]);
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // Scroll indicator
                Rectangle {
                    anchors.right: parent.right
                    anchors.rightMargin: 1
                    y: popoutFlickable.visibleArea.yPosition * popoutFlickable.height
                    height: Math.max(16, popoutFlickable.visibleArea.heightRatio * popoutFlickable.height)
                    width: 3
                    radius: 1.5
                    color: Theme.withAlpha(Theme.surfaceText, 0.25)
                    visible: popoutFlickable.contentHeight > popoutFlickable.height
                }
            }
        }
    }

    popoutWidth: 380
}
