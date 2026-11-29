import QtQuick
import Quickshell
import qs

BarItem {
    id: root

    readonly property string elapsed: {
        const s = Math.floor(Math.max(0, seconds.date - Recorder.started) / 1000);
        return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0");
    }

    name: "recording"
    shown: Recorder.recording
    viewWidth: 240

    SystemClock {
        id: seconds

        enabled: Recorder.recording
        precision: SystemClock.Seconds
    }

    Rectangle {
        anchors.verticalCenter: parent.verticalCenter
        width: 9
        height: 9
        radius: 4.5
        color: Theme.red

        SequentialAnimation on opacity {
            running: Recorder.recording
            loops: Animation.Infinite

            NumberAnimation {
                to: 0.35
                duration: 700
                easing.type: Easing.InOutSine
            }

            NumberAnimation {
                to: 1
                duration: 700
                easing.type: Easing.InOutSine
            }
        }
    }

    Label {
        anchors.verticalCenter: parent.verticalCenter
        width: Math.max(implicitWidth, 30)
        font.weight: Font.DemiBold
        font.features: {
            "tnum": 1
        }
        text: root.elapsed
    }

    view: Column {
        spacing: 6

        Label {
            width: parent.width
            font.weight: Font.DemiBold
            text: "Recording the screen"
        }

        Label {
            width: parent.width
            color: Theme.subtext
            font.pixelSize: 12
            text: Recorder.file.split("/").pop()
        }

        ListRow {
            width: parent.width
            glyph: 0xF04DB
            text: "Stop and save"
            onClicked: Recorder.stop()
        }
    }
}
