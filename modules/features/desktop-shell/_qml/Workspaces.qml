import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Widgets

Row {
    id: root

    required property ShellScreen screen

    readonly property HyprlandMonitor monitor: Hyprland.monitorFor(screen)
    readonly property var workspaces: Hyprland.workspaces.values.filter(w => w.id > 0 && w.monitor === root.monitor).sort((a, b) => a.id - b.id)

    function appsOn(workspace) {
        const seen = [];
        for (const window of workspace.toplevels.values) {
            const id = window.wayland?.appId || window.lastIpcObject?.class || "";
            if (id !== "" && !seen.includes(id))
                seen.push(id);
        }
        return seen.slice(0, 4);
    }

    function iconFor(appId) {
        DesktopEntries.applications.values;
        const entry = DesktopEntries.heuristicLookup(appId);
        return entry ? Quickshell.iconPath(entry.icon, true) : "";
    }

    anchors.verticalCenter: parent?.verticalCenter
    spacing: 2

    Repeater {
        model: root.workspaces

        Rectangle {
            id: chip

            required property HyprlandWorkspace modelData

            readonly property bool current: modelData.id === root.monitor?.activeWorkspace?.id
            readonly property var apps: root.appsOn(modelData)

            anchors.verticalCenter: parent.verticalCenter
            width: content.implicitWidth + 14
            height: Theme.pill - 6
            radius: height / 2
            color: current ? Qt.rgba(1, 1, 1, 0.14) : hover.hovered ? Qt.rgba(1, 1, 1, 0.06) : "transparent"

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

            HoverHandler {
                id: hover
            }

            TapHandler {
                onTapped: chip.modelData.activate()
            }

            Row {
                id: content

                anchors.centerIn: parent
                spacing: 6

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    color: chip.modelData.urgent ? Theme.red : chip.current ? Theme.text : Theme.muted
                    font.family: Theme.mono
                    font.pixelSize: 12
                    font.weight: Font.Bold
                    text: chip.modelData.id

                    Behavior on color {
                        ColorAnimation {
                            duration: Theme.fast
                        }
                    }
                }

                Repeater {
                    model: chip.apps

                    IconImage {
                        required property string modelData

                        anchors.verticalCenter: parent.verticalCenter
                        implicitSize: 13
                        source: root.iconFor(modelData)
                        opacity: chip.current ? 1 : 0.55
                        visible: source != ""

                        Behavior on opacity {
                            NumberAnimation {
                                duration: Theme.fast
                            }
                        }
                    }
                }
            }
        }
    }
}
