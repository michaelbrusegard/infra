import QtQuick
import Quickshell
import Quickshell.Hyprland

Row {
    id: root

    required property ShellScreen screen

    readonly property HyprlandMonitor monitor: Hyprland.monitorFor(screen)
    readonly property var workspaces: Hyprland.workspaces.values.filter(w => w.id > 0 && w.monitor === root.monitor).sort((a, b) => a.id - b.id)

    anchors.verticalCenter: parent?.verticalCenter
    spacing: 6

    Repeater {
        model: root.workspaces

        Rectangle {
            required property HyprlandWorkspace modelData

            readonly property bool current: modelData.id === root.monitor?.activeWorkspace?.id

            anchors.verticalCenter: parent.verticalCenter
            width: current ? 18 : 6
            height: 6
            radius: 3
            color: modelData.urgent ? Theme.red : current ? Theme.text : Theme.muted

            Behavior on width {
                NumberAnimation {
                    duration: Theme.smooth
                    easing.type: Easing.OutBack
                    easing.overshoot: Theme.overshoot
                }
            }

            Behavior on color {
                ColorAnimation {
                    duration: Theme.fast
                }
            }

            MouseArea {
                anchors.fill: parent
                anchors.margins: -4
                cursorShape: Qt.PointingHandCursor
                onClicked: parent.modelData.activate()
            }
        }
    }
}
