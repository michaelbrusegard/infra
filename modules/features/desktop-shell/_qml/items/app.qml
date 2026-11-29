import QtQuick
import Quickshell
import Quickshell.Widgets
import qs

BarItem {
    id: root

    readonly property var window: Wm.activeWindow(island.bar.modelData)
    readonly property string appId: Wm.appId(window)
    readonly property var entry: Wm.entryFor(appId)
    readonly property string appName: {
        if (entry)
            return entry.name;
        const last = appId.split(".").pop();
        return last.charAt(0).toUpperCase() + last.slice(1);
    }
    readonly property string title: window?.title ?? ""
    readonly property bool live: window !== null && appId !== ""

    // What the bar shows. It changes in one cross-fade once the switch has
    // settled, and holds through a passing empty workspace, so switching
    // workspaces never folds the item away and back.
    property string shownName: ""
    property string shownTitle: ""
    property bool holding: false

    function settle() {
        if (!root.live)
            return;
        if (root.shownName === "" && root.shownTitle === "") {
            root.shownName = root.appName;
            root.shownTitle = root.title === root.appName ? "" : root.title;
            return;
        }
        swap.restart();
    }

    name: "app"
    shown: live || holding
    viewWidth: 480

    onLiveChanged: {
        if (live) {
            hold.stop();
            root.holding = false;
        } else {
            root.holding = true;
            hold.restart();
        }
    }
    onAppNameChanged: coalesce.restart()
    onTitleChanged: coalesce.restart()
    Component.onCompleted: settle()

    Timer {
        id: coalesce

        interval: 60
        onTriggered: root.settle()
    }

    Timer {
        id: hold

        interval: 450
        onTriggered: {
            root.holding = false;
            root.shownName = "";
            root.shownTitle = "";
        }
    }

    SequentialAnimation {
        id: swap

        NumberAnimation {
            target: texts
            property: "opacity"
            to: 0
            duration: Theme.fadeOut
            easing.type: Easing.OutQuad
        }

        ScriptAction {
            script: {
                root.shownName = root.appName;
                root.shownTitle = root.title === root.appName ? "" : root.title;
                marquee.restart();
            }
        }

        NumberAnimation {
            target: texts
            property: "opacity"
            to: 1
            duration: Theme.fadeIn
            easing.type: Easing.OutCubic
        }
    }

    Row {
        id: texts

        anchors.verticalCenter: parent.verticalCenter
        spacing: 6

        Label {
            anchors.verticalCenter: parent.verticalCenter
            font.weight: Font.DemiBold
            text: root.shownName
        }

        // A long title rests at its start behind a soft edge, and scrolls
        // once to its end when the window takes focus.
        Item {
            id: titleBox

            readonly property real overflow: Math.max(0, titleText.implicitWidth - width)

            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(titleText.implicitWidth, 220)
            height: titleText.implicitHeight
            visible: root.shownTitle !== ""
            clip: true

            Label {
                id: titleText

                elide: Text.ElideNone
                color: Theme.subtext
                font.pixelSize: 12
                text: root.shownTitle
            }

            Rectangle {
                anchors.right: parent.right
                width: 18
                height: parent.height
                visible: titleBox.overflow > 0
                opacity: titleText.x > -titleBox.overflow + 1 ? 1 : 0
                gradient: Gradient {
                    orientation: Gradient.Horizontal

                    GradientStop {
                        position: 0
                        color: "transparent"
                    }

                    GradientStop {
                        position: 1
                        color: Theme.black
                    }
                }

                Behavior on opacity {
                    Fade {}
                }
            }

            Rectangle {
                width: 18
                height: parent.height
                opacity: titleText.x < -1 ? 1 : 0
                gradient: Gradient {
                    orientation: Gradient.Horizontal

                    GradientStop {
                        position: 0
                        color: Theme.black
                    }

                    GradientStop {
                        position: 1
                        color: "transparent"
                    }
                }

                Behavior on opacity {
                    Fade {}
                }
            }

            SequentialAnimation {
                id: marquee

                ScriptAction {
                    script: titleText.x = 0
                }

                PauseAnimation {
                    duration: 900
                }

                NumberAnimation {
                    target: titleText
                    property: "x"
                    to: -titleBox.overflow
                    duration: Math.max(1, titleBox.overflow * 28)
                    easing.type: Easing.InOutSine
                }

                PauseAnimation {
                    duration: 1400
                }

                NumberAnimation {
                    target: titleText
                    property: "x"
                    to: 0
                    duration: 600
                    easing.type: Easing.InOutSine
                }
            }
        }
    }

    readonly property var ipc: window?.lastIpcObject ?? ({})
    readonly property var siblings: current ? Wm.windowsOf(appId) : []

    onCurrentChanged: {
        if (current)
            Wm.refresh();
        SysInfo.watchPid = current ? (ipc.pid ?? 0) : 0;
    }
    onIpcChanged: if (current)
        SysInfo.watchPid = ipc.pid ?? 0

    view: Column {
        spacing: 14

        Row {
            width: parent.width
            spacing: 14

            IconImage {
                implicitSize: 48
                source: Wm.iconFor(root.appId)
            }

            Column {
                width: parent.width - 62
                spacing: 3

                Label {
                    width: parent.width
                    font.pixelSize: 15
                    font.weight: Font.DemiBold
                    text: root.appName
                }

                Label {
                    width: parent.width
                    color: Theme.subtext
                    font.pixelSize: 12
                    wrapMode: Text.Wrap
                    maximumLineCount: 3
                    text: root.title
                }

                Label {
                    width: parent.width
                    topPadding: 2
                    color: Theme.muted
                    font.pixelSize: 11
                    font.features: {
                        "tnum": 1
                    }
                    text: {
                        const parts = [];
                        if (root.window?.workspace)
                            parts.push("workspace " + root.window.workspace.id);
                        if (root.window?.monitor?.name)
                            parts.push(root.window.monitor.name);
                        parts.push(root.ipc.fullscreen ? "fullscreen" : root.ipc.floating ? "floating" : "tiled");
                        if (root.ipc.xwayland)
                            parts.push("xwayland");
                        if (root.ipc.pid)
                            parts.push("pid " + root.ipc.pid);
                        return parts.join("  ·  ");
                    }
                }

                Label {
                    width: parent.width
                    visible: SysInfo.app !== null
                    color: Theme.muted
                    font.pixelSize: 11
                    font.features: {
                        "tnum": 1
                    }
                    text: SysInfo.app ? Math.round(SysInfo.app.share * 100) + "% cpu  ·  " + SysInfo.size(SysInfo.app.memory) + "  ·  " + SysInfo.app.count + (SysInfo.app.count === 1 ? " process" : " processes") : ""
                }
            }
        }

        Column {
            width: parent.width
            spacing: 2
            visible: root.siblings.length > 1

            Heading {
                text: root.siblings.length + " windows"
            }

            Repeater {
                model: root.siblings

                ListRow {
                    required property var modelData

                    width: parent.width
                    height: 30
                    glyph: modelData === root.window ? 0xF012C : 0xF05B0
                    text: modelData.title || root.appName
                    detail: modelData.workspace ? String(modelData.workspace.id) : ""
                    selected: modelData === root.window
                    onClicked: Wm.focus(modelData)
                }
            }
        }

        Flow {
            width: parent.width
            spacing: 6

            Chip {
                glyph: 0xF05B2
                text: "Float"
                checked: root.ipc.floating ?? false
                onToggled: Wm.toggleFloating()
            }

            Chip {
                glyph: 0xF0293
                text: "Fullscreen"
                checked: root.ipc.fullscreen > 0
                onToggled: Wm.toggleFullscreen()
            }

            Label {
                height: 26
                leftPadding: 8
                verticalAlignment: Text.AlignVCenter
                color: Theme.muted
                font.pixelSize: 11
                text: "move to"
            }

            Repeater {
                model: 6

                Chip {
                    required property int index

                    visible: index + 1 !== root.window?.workspace?.id
                    text: String(index + 1)
                    onToggled: Wm.moveTo(index + 1)
                }
            }

            Chip {
                glyph: 0xF0156
                text: "Close"
                onToggled: Wm.close()
            }
        }
    }
}
