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
