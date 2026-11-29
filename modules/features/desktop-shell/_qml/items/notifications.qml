import QtQuick
import Quickshell
import Quickshell.Services.Notifications
import Quickshell.Widgets
import qs

// A new notification holds this item open until it expires; otherwise it
// shows what went by unseen, and opens into the history and do not disturb.
BarItem {
    id: root

    readonly property var notification: Notifs.current

    function iconFor(entry) {
        if (!entry)
            return "";
        if (entry.image !== "")
            return entry.image;
        if (entry.appIcon !== "")
            return Quickshell.iconPath(entry.appIcon, true);
        DesktopEntries.applications.values;
        const desktop = DesktopEntries.heuristicLookup(entry.desktopEntry || entry.appName);
        return desktop ? Quickshell.iconPath(desktop.icon, true) : "";
    }

    function ago(time) {
        const minutes = Math.floor((clock.date - time) / 60000);
        if (minutes < 1)
            return "now";
        if (minutes < 60)
            return minutes + "m";
        if (minutes < 1440)
            return Math.floor(minutes / 60) + "h";
        return Qt.formatDate(time, "d MMM");
    }

    name: "notifications"
    shown: Notifs.unseen > 0 || Notifs.dnd || notification !== null || pinned
    demanding: notification !== null && island.bar.focused
    viewWidth: 340

    onPinnedChanged: if (pinned)
        Notifs.unseen = 0

    SystemClock {
        id: clock

        precision: SystemClock.Minutes
    }

    Timer {
        interval: {
            const n = root.notification;
            return n && n.expireTimeout > 0 ? n.expireTimeout : 5000;
        }
        running: root.notification !== null && root.notification.urgency !== NotificationUrgency.Critical && root.island.bar.focused && !(root.current && root.island.inside)
        onTriggered: Notifs.expireCurrent()
    }

    component Entry: Rectangle {
        id: entry

        required property var info
        property bool live: false

        height: body.implicitHeight + 20
        radius: 14
        color: Qt.rgba(1, 1, 1, live ? 0 : 0.05)

        HoverHandler {
            id: entryHover
        }

        IconImage {
            id: icon

            x: entry.live ? 0 : 10
            y: 10
            implicitSize: source == "" ? 0 : entry.live ? 36 : 26
            source: root.iconFor(entry.info)
        }

        Column {
            id: body

            x: icon.x + icon.width + (icon.width > 0 ? 10 : 0)
            y: 10
            width: entry.width - x - (entry.live ? 0 : 30)
            spacing: 1

            Label {
                width: parent.width
                color: Theme.muted
                font.pixelSize: 11
                text: entry.info.appName + (entry.info.time ? "  ·  " + root.ago(entry.info.time) : "")
            }

            Label {
                width: parent.width
                font.weight: Font.DemiBold
                text: entry.info.summary
            }

            Label {
                width: parent.width
                visible: text !== ""
                wrapMode: Text.Wrap
                maximumLineCount: entry.live ? 3 : 2
                color: Theme.subtext
                font.pixelSize: 12
                text: entry.info.body
            }
        }

        Rectangle {
            anchors.right: parent.right
            anchors.rightMargin: 4
            y: 4
            width: 24
            height: 24
            radius: 12
            visible: !entry.live
            opacity: entryHover.hovered ? 1 : 0
            color: removeHover.hovered ? Theme.hover : "transparent"

            Behavior on opacity {
                Fade {}
            }

            Glyph {
                anchors.centerIn: parent
                color: Theme.subtext
                code: 0xF0156
            }

            HoverHandler {
                id: removeHover

                cursorShape: Qt.PointingHandCursor
            }

            TapHandler {
                onTapped: Notifs.remove(entry.info.key)
            }
        }
    }

    Glyph {
        anchors.verticalCenter: parent.verticalCenter
        color: Notifs.dnd ? Theme.muted : Theme.text
        code: Notifs.dnd ? 0xF009B : Notifs.unseen > 0 || root.notification ? 0xF009A : 0xF009C
    }

    Label {
        anchors.verticalCenter: parent.verticalCenter
        visible: Notifs.unseen > 0
        color: Theme.accent
        font.pixelSize: 12
        font.weight: Font.DemiBold
        font.features: {
            "tnum": 1
        }
        text: Notifs.unseen
    }

    peek: Column {
        spacing: 6

        Item {
            width: parent.width
            height: live.height
            visible: root.notification !== null

            Entry {
                id: live

                width: parent.width
                live: true
                info: root.notification ?? {
                    appName: "",
                    summary: "",
                    body: "",
                    image: "",
                    appIcon: "",
                    desktopEntry: ""
                }
            }

            MouseArea {
                z: -1
                anchors.fill: parent
                acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                cursorShape: Qt.PointingHandCursor
                onClicked: mouse => mouse.button === Qt.LeftButton ? Notifs.invokeCurrent() : Notifs.dismissCurrent()
            }
        }

        Flow {
            readonly property var actions: (root.notification?.actions ?? []).filter(a => a.identifier !== "default")

            width: parent.width
            leftPadding: root.iconFor(root.notification) !== "" ? 46 : 0
            spacing: 6
            visible: actions.length > 0

            Repeater {
                model: parent.actions

                Rectangle {
                    id: action

                    required property var modelData

                    width: actionLabel.implicitWidth + 24
                    height: 28
                    radius: 14
                    color: actionHover.hovered || activeFocus ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(1, 1, 1, 0.08)
                    border.width: activeFocus ? 1 : 0
                    border.color: Theme.focusRing
                    activeFocusOnTab: true
                    Keys.onSpacePressed: Notifs.invokeAction(modelData)
                    Keys.onReturnPressed: Notifs.invokeAction(modelData)

                    Label {
                        id: actionLabel

                        anchors.centerIn: parent
                        font.pixelSize: 12
                        font.weight: Font.Medium
                        text: action.modelData.text
                    }

                    HoverHandler {
                        id: actionHover

                        cursorShape: Qt.PointingHandCursor
                    }

                    TapHandler {
                        onTapped: Notifs.invokeAction(action.modelData)
                    }
                }
            }
        }

        Column {
            width: parent.width
            spacing: 6
            visible: root.notification === null

            Label {
                leftPadding: 4
                font.weight: Font.DemiBold
                text: Notifs.dnd ? "Do not disturb" : "Notifications"
            }

            Label {
                leftPadding: 4
                bottomPadding: 4
                visible: Notifs.history.length === 0
                color: Theme.muted
                font.pixelSize: 12
                text: "Nothing new"
            }

            Repeater {
                model: root.pinned ? [] : Notifs.history.slice(0, 3)

                Entry {
                    required property var modelData

                    width: parent.width
                    info: modelData
                }
            }

            Label {
                leftPadding: 4
                visible: !root.pinned && Notifs.history.length > 3
                color: Theme.muted
                font.pixelSize: 11
                text: "and " + (Notifs.history.length - 3) + " more"
            }
        }
    }

    panel: Column {
        spacing: 6

        Switch {
            width: parent.width
            glyph: 0xF009B
            text: "Do not disturb"
            detail: Notifs.dnd ? "Holding notifications" : ""
            checked: Notifs.dnd
            onToggled: Notifs.dnd = !Notifs.dnd
        }

        Flickable {
            width: parent.width
            height: Math.min(list.implicitHeight, 360)
            visible: Notifs.history.length > 0
            contentHeight: list.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            Column {
                id: list

                width: parent.width
                spacing: 6

                Repeater {
                    model: Notifs.history

                    Entry {
                        required property var modelData

                        width: list.width
                        info: modelData
                    }
                }
            }
        }

        ListRow {
            width: parent.width
            visible: Notifs.history.length > 0
            glyph: 0xF045A
            text: "Clear all"
            onClicked: Notifs.clear()
        }
    }
}
