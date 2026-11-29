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
    viewWidth: 320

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

    peek: Row {
        spacing: 12

        IconImage {
            implicitSize: 36
            source: Wm.iconFor(root.appId)
        }

        Column {
            width: parent.width - 48
            spacing: 2

            Label {
                width: parent.width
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
                color: Theme.muted
                font.family: Theme.mono
                font.pixelSize: 10
                topPadding: 2
                text: root.appId + (root.window?.workspace ? "  ·  workspace " + root.window.workspace.id : "")
            }
        }
    }
}
