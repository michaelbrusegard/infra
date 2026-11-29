import QtQuick
import Quickshell
import Quickshell.Widgets
import qs

BarItem {
    id: root

    readonly property var screen: island.bar.modelData
    readonly property var list: Wm.workspaces(screen)
    readonly property int activeId: Wm.activeWorkspace(screen)

    function appsOn(workspace) {
        const seen = [];
        for (const window of Wm.windows(workspace)) {
            const id = Wm.appId(window);
            if (id !== "" && !seen.includes(id))
                seen.push(id);
        }
        return seen;
    }

    name: "workspaces"
    viewWidth: 300

    Repeater {
        model: ScriptModel {
            values: root.list
        }

        Rectangle {
            id: chip

            required property var modelData
            readonly property bool current: modelData.id === root.activeId
            readonly property var apps: root.appsOn(modelData).slice(0, 4)
            property bool born: false

            anchors.verticalCenter: parent.verticalCenter
            width: born ? content.implicitWidth + 14 : 0
            height: Theme.pill - 8
            radius: height / 2
            clip: true
            color: current ? Qt.rgba(1, 1, 1, 0.14) : chipHover.hovered ? Theme.hover : "transparent"
            Component.onCompleted: born = true

            Behavior on width {
                Spring {
                    calm: true
                }
            }

            Behavior on color {
                ColorAnimation {
                    duration: Theme.fast
                }
            }

            HoverHandler {
                id: chipHover
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: chip.modelData.activate()
            }

            Row {
                id: content

                anchors.centerIn: parent
                spacing: 5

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
                        source: Wm.iconFor(modelData)
                        opacity: chip.current ? 1 : 0.55
                        visible: source != ""

                        Behavior on opacity {
                            Fade {}
                        }
                    }
                }
            }
        }
    }

    peek: Column {
        spacing: 2

        Repeater {
            model: root.list

            Rectangle {
                id: row

                required property var modelData
                readonly property var windows: Wm.windows(modelData).slice(0, 5)

                width: parent.width
                height: rows.implicitHeight + 12
                radius: 12
                color: rowHover.hovered ? Theme.hover : modelData.id === root.activeId ? Qt.rgba(1, 1, 1, 0.04) : "transparent"

                HoverHandler {
                    id: rowHover

                    cursorShape: Qt.PointingHandCursor
                }

                TapHandler {
                    onTapped: row.modelData.activate()
                }

                Text {
                    x: 10
                    y: 7
                    width: 16
                    color: row.modelData.id === root.activeId ? Theme.accent : Theme.muted
                    font.family: Theme.mono
                    font.pixelSize: 12
                    font.weight: Font.Bold
                    text: row.modelData.id
                }

                Column {
                    id: rows

                    x: 34
                    y: 6
                    width: row.width - 44
                    spacing: 3

                    Label {
                        visible: row.windows.length === 0
                        color: Theme.muted
                        font.pixelSize: 12
                        text: "Empty"
                    }

                    Repeater {
                        model: row.windows

                        Row {
                            required property var modelData

                            width: rows.width
                            spacing: 8

                            IconImage {
                                anchors.verticalCenter: parent.verticalCenter
                                implicitSize: 14
                                source: Wm.iconFor(Wm.appId(parent.modelData))
                            }

                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - 22
                                color: Theme.subtext
                                font.pixelSize: 12
                                text: parent.modelData.title || Wm.appId(parent.modelData)
                            }
                        }
                    }
                }
            }
        }
    }
}
