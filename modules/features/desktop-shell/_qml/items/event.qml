import QtQuick
import Quickshell
import qs

// The next event, from 15 minutes before it starts.
BarItem {
    id: root

    readonly property var event: Agenda.next
    readonly property real minutes: event ? Math.round((Date.parse(event.start) - clock.date) / 60000) : 0
    readonly property string when: minutes > 0 ? "in " + minutes + " min" : "now"

    name: "event"
    shown: event !== null
    viewWidth: 280

    SystemClock {
        id: clock

        precision: SystemClock.Minutes
    }

    Glyph {
        anchors.verticalCenter: parent.verticalCenter
        color: root.event?.color || Theme.accent
        code: 0xF16E1
    }

    Label {
        anchors.verticalCenter: parent.verticalCenter
        width: Math.min(implicitWidth, 180)
        font.weight: Font.Medium
        text: root.event?.title ?? ""
    }

    Label {
        anchors.verticalCenter: parent.verticalCenter
        color: Theme.subtext
        font.pixelSize: 12
        font.features: {
            "tnum": 1
        }
        text: root.when
    }

    view: Column {
        spacing: 2

        Label {
            width: parent.width
            font.pixelSize: 15
            font.weight: Font.DemiBold
            wrapMode: Text.Wrap
            maximumLineCount: 2
            text: root.event?.title ?? ""
        }

        Label {
            width: parent.width
            color: Theme.subtext
            font.pixelSize: 12
            font.features: {
                "tnum": 1
            }
            text: root.event ? Qt.formatTime(new Date(root.event.start), "HH:mm") + " – " + Qt.formatTime(new Date(root.event.end), "HH:mm") + "  ·  " + root.when : ""
        }

        Label {
            width: parent.width
            color: Theme.muted
            font.pixelSize: 11
            text: root.event?.calendar ?? ""
        }
    }
}
