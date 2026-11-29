import QtQuick
import qs

BarItem {
    id: root

    name: "timer"
    shown: Countdown.running
    viewWidth: 240

    Glyph {
        anchors.verticalCenter: parent.verticalCenter
        color: Theme.accent
        code: 0xF13AB
    }

    Label {
        anchors.verticalCenter: parent.verticalCenter
        width: Math.max(implicitWidth, 34)
        font.weight: Font.DemiBold
        font.features: {
            "tnum": 1
        }
        text: Countdown.format(Countdown.remaining)
    }

    view: Column {
        spacing: 8

        Label {
            width: parent.width
            color: Theme.subtext
            font.pixelSize: 12
            text: Countdown.label || "Timer"
        }

        Label {
            font.pixelSize: 26
            font.weight: Font.DemiBold
            font.features: {
                "tnum": 1
            }
            text: Countdown.format(Countdown.remaining)
        }

        Meter {
            width: parent.width
            value: Countdown.length > 0 ? Countdown.remaining / Countdown.length : 0
            tint: Theme.accent
        }

        ListRow {
            width: parent.width
            glyph: 0xF0156
            text: "Cancel timer"
            onClicked: Countdown.end = 0
        }
    }
}
