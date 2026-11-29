import QtQuick
import Quickshell
import Quickshell.Services.Notifications
import Quickshell.Widgets
import qs

// A new notification holds this item open until it expires. Otherwise it
// shows the history, grouped by app, with a way to clear it; clicking adds do
// not disturb and the grouping switch.
BarItem {
    id: root

    readonly property var notification: Notifs.current
    property var opened: []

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

    function toggleGroup(app) {
        root.opened = root.opened.includes(app) ? root.opened.filter(a => a !== app) : root.opened.concat([app]);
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

    component Close: Rectangle {
        id: close

        signal tapped

        width: 22
        height: 22
        radius: 11
        color: closeHover.hovered ? Theme.hover : "transparent"

        Glyph {
            anchors.centerIn: parent
            color: Theme.subtext
            font.pixelSize: 12
            code: 0xF0156
        }

        HoverHandler {
            id: closeHover

            cursorShape: Qt.PointingHandCursor
        }

        TapHandler {
            onTapped: close.tapped()
        }
    }

    // One notification in the history. It folds away when it leaves.
    component Card: Item {
        id: card

        required property var info
        property bool withApp: false
        readonly property bool leaving: Notifs.leaving.includes(info.key)

        height: leaving ? 0 : body.implicitHeight + 14
        opacity: leaving ? 0 : 1
        clip: true

        Behavior on height {
            Spring {
                calm: true
            }
        }

        Behavior on opacity {
            Fade {}
        }

        HoverHandler {
            id: cardHover
        }

        Rectangle {
            anchors.fill: parent
            anchors.bottomMargin: 4
            radius: 12
            color: Qt.rgba(1, 1, 1, cardHover.hovered ? 0.07 : 0.045)
        }

        Column {
            id: body

            x: 10
            y: 7
            width: card.width - 44
            spacing: 1

            Label {
                width: parent.width
                color: Theme.muted
                font.pixelSize: 10
                text: (card.withApp ? card.info.appName + "  ·  " : "") + root.ago(card.info.time)
            }

            Label {
                width: parent.width
                font.pixelSize: 12
                font.weight: Font.DemiBold
                text: card.info.summary
            }

            Label {
                width: parent.width
                visible: text !== ""
                wrapMode: Text.Wrap
                maximumLineCount: 2
                color: Theme.subtext
                font.pixelSize: 11
                text: card.info.body
            }
        }

        Close {
            anchors.right: parent.right
            anchors.rightMargin: 6
            y: 6
            opacity: cardHover.hovered ? 1 : 0
            onTapped: Notifs.remove([card.info.key])

            Behavior on opacity {
                Fade {}
            }
        }
    }

    // An app's notifications: the newest with a count of the rest, or all
    // of them once clicked open.
    component Group: Column {
        id: group

        required property var modelData
        readonly property var live: Notifs.groups.find(g => g.app === modelData.app) ?? modelData
        readonly property var entries: live.entries
        readonly property bool expanded: root.opened.includes(live.app)
        readonly property bool leaving: entries.every(e => Notifs.leaving.includes(e.key))

        spacing: 2
        opacity: leaving ? 0 : 1

        Behavior on opacity {
            Fade {}
        }

        Item {
            width: group.width
            height: group.leaving ? 0 : 26
            clip: true

            Behavior on height {
                Spring {
                    calm: true
                }
            }

            HoverHandler {
                id: headHover

                cursorShape: Qt.PointingHandCursor
            }

            TapHandler {
                onTapped: root.toggleGroup(group.live.app)
            }

            IconImage {
                id: appIcon

                x: 4
                anchors.verticalCenter: parent.verticalCenter
                implicitSize: 16
                source: root.iconFor(group.entries[0])
            }

            Label {
                id: appName

                anchors.left: appIcon.right
                anchors.leftMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(implicitWidth, parent.width - 120)
                font.pixelSize: 12
                font.weight: Font.DemiBold
                text: group.live.app
            }

            Label {
                anchors.left: appName.right
                anchors.leftMargin: 6
                anchors.verticalCenter: parent.verticalCenter
                visible: group.entries.length > 1
                color: Theme.muted
                font.pixelSize: 11
                font.features: {
                    "tnum": 1
                }
                text: group.entries.length
            }

            Glyph {
                anchors.right: clear.left
                anchors.rightMargin: 4
                anchors.verticalCenter: parent.verticalCenter
                visible: group.entries.length > 1
                color: headHover.hovered ? Theme.text : Theme.muted
                font.pixelSize: 13
                rotation: group.expanded ? 90 : 0
                code: 0xF0142

                Behavior on rotation {
                    Spring {
                        calm: true
                    }
                }
            }

            Close {
                id: clear

                anchors.right: parent.right
                anchors.rightMargin: 6
                anchors.verticalCenter: parent.verticalCenter
                onTapped: Notifs.remove(group.entries.map(e => e.key))
            }
        }

        Repeater {
            model: ScriptModel {
                objectProp: "key"
                values: group.expanded ? group.entries : group.entries.slice(0, 1)
            }

            Card {
                required property var modelData

                width: group.width
                info: modelData
            }
        }

        Label {
            leftPadding: 10
            bottomPadding: 4
            visible: !group.expanded && group.entries.length > 1 && !group.leaving
            color: Theme.muted
            font.pixelSize: 11
            text: "+" + (group.entries.length - 1) + " more"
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

    flash: FlashLevel {
        glyph: Notifs.dnd ? 0xF009B : 0xF009A
        label: "Do not disturb"
        value: Notifs.dnd ? "On" : "Off"
        off: !Notifs.dnd
    }

    peek: Column {
        spacing: 6

        Item {
            width: parent.width
            height: live.implicitHeight
            visible: root.notification !== null

            Row {
                id: live

                width: parent.width
                spacing: 10

                IconImage {
                    implicitSize: source == "" ? 0 : 36
                    source: root.iconFor(root.notification)
                }

                Column {
                    width: parent.width - 46
                    spacing: 1

                    Label {
                        width: parent.width
                        color: Theme.muted
                        font.pixelSize: 11
                        text: root.notification?.appName ?? ""
                    }

                    Label {
                        width: parent.width
                        font.weight: Font.DemiBold
                        text: root.notification?.summary ?? ""
                    }

                    Label {
                        width: parent.width
                        visible: text !== ""
                        wrapMode: Text.Wrap
                        maximumLineCount: 3
                        color: Theme.subtext
                        font.pixelSize: 12
                        text: root.notification?.body ?? ""
                    }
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

            Item {
                width: parent.width
                height: 22

                Label {
                    x: 4
                    anchors.verticalCenter: parent.verticalCenter
                    font.weight: Font.DemiBold
                    text: (Notifs.dnd ? "Do not disturb" : "Notifications") + (Notifs.history.length > 0 ? "  " : "")
                }

                Rectangle {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    width: clearLabel.implicitWidth + 20
                    height: 22
                    radius: 11
                    visible: Notifs.history.length > 0
                    color: clearHover.hovered || activeFocus ? Theme.hover : Theme.track
                    border.width: activeFocus ? 1 : 0
                    border.color: Theme.focusRing
                    activeFocusOnTab: visible
                    Keys.onSpacePressed: Notifs.clear()
                    Keys.onReturnPressed: Notifs.clear()

                    Label {
                        id: clearLabel

                        anchors.centerIn: parent
                        color: Theme.subtext
                        font.pixelSize: 11
                        font.weight: Font.Medium
                        text: "Clear all"
                    }

                    HoverHandler {
                        id: clearHover

                        cursorShape: Qt.PointingHandCursor
                    }

                    TapHandler {
                        onTapped: Notifs.clear()
                    }
                }
            }

            Label {
                leftPadding: 4
                bottomPadding: 4
                visible: Notifs.history.length === 0
                color: Theme.muted
                font.pixelSize: 12
                text: "Nothing new"
            }

            Flickable {
                width: parent.width
                height: Math.min(list.implicitHeight, 420)
                visible: Notifs.history.length > 0
                contentHeight: list.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds

                Behavior on height {
                    Spring {
                        calm: true
                    }
                }

                Column {
                    id: list

                    width: parent.width
                    spacing: 6

                    Repeater {
                        model: ScriptModel {
                            objectProp: "app"
                            values: Notifs.grouped ? Notifs.groups : []
                        }

                        Group {
                            width: list.width
                        }
                    }

                    Repeater {
                        model: ScriptModel {
                            objectProp: "key"
                            values: Notifs.grouped ? [] : Notifs.history
                        }

                        Card {
                            required property var modelData

                            width: list.width
                            info: modelData
                            withApp: true
                        }
                    }
                }
            }
        }
    }

    panel: Column {
        spacing: 2

        Switch {
            width: parent.width
            glyph: 0xF009B
            text: "Do not disturb"
            detail: Notifs.dnd ? "Holding notifications" : ""
            checked: Notifs.dnd
            onToggled: Notifs.dnd = !Notifs.dnd
        }

        Switch {
            width: parent.width
            glyph: 0xF0C99
            text: "Group by app"
            checked: Notifs.grouped
            onToggled: Notifs.grouped = !Notifs.grouped
        }
    }
}
