import QtQuick
import Quickshell
import Quickshell.Services.Notifications
import Quickshell.Widgets
import qs

// A new notification holds this item open until it expires. Otherwise
// hovering shows the history, grouped by app, with do not disturb, the
// grouping switch and a way to clear it. The card stays, empty, once the last
// one is cleared.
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

    // The shell's own notifications name a glyph and a colour instead of an
    // icon, so they draw like the rest of the bar.
    function glyphOf(entry) {
        const code = entry?.glyph ?? entry?.hints?.["x-shell-glyph"] ?? "";
        return code === "" ? 0 : parseInt(code, 16);
    }

    function toneOf(entry) {
        const tone = entry?.tone ?? entry?.hints?.["x-shell-tone"] ?? "";
        return Theme[tone] ?? Theme.accent;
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

    flashWidth: 160
    name: "notifications"
    shown: true
    demanding: notification !== null && island.bar.focused
    viewWidth: 400

    onCurrentChanged: if (current)
        Notifs.unseen = 0
    // The next toast gets its own time, not what was left of the last one.
    onNotificationChanged: if (expiry.running)
        expiry.restart()

    SystemClock {
        id: clock

        precision: SystemClock.Minutes
    }

    Timer {
        id: expiry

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

    // An app's icon, or a shell notification's glyph on a disc of its colour.
    // A notification with neither keeps the space, so the text lines up.
    component Badge: Item {
        id: badge

        required property var entry
        required property int size
        readonly property int code: root.glyphOf(entry)
        readonly property color tone: root.toneOf(entry)

        implicitWidth: size
        implicitHeight: size

        Rectangle {
            anchors.fill: parent
            radius: width / 2
            visible: badge.code !== 0 && badge.size > 20
            color: Qt.rgba(badge.tone.r, badge.tone.g, badge.tone.b, 0.16)
        }

        Glyph {
            anchors.centerIn: parent
            visible: badge.code !== 0
            color: badge.tone
            font.pixelSize: badge.size > 20 ? Math.round(badge.size * 0.5) : badge.size
            code: badge.code
        }

        IconImage {
            anchors.fill: parent
            visible: badge.code === 0
            source: badge.code === 0 ? root.iconFor(badge.entry) : ""
        }

        Glyph {
            anchors.centerIn: parent
            visible: badge.code === 0 && root.iconFor(badge.entry) === "" && badge.size > 20
            color: Theme.muted
            font.pixelSize: Math.round(badge.size * 0.5)
            code: 0xF009A
        }
    }

    // One notification in the history. It folds away when it leaves.
    component Card: Item {
        id: card

        required property var info
        property bool withApp: false
        readonly property bool leaving: Notifs.leaving.includes(info.key)

        height: leaving ? 0 : body.implicitHeight + 28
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
            anchors.bottomMargin: 6
            radius: 14
            color: Qt.rgba(1, 1, 1, cardHover.hovered ? 0.07 : 0.045)
        }

        Column {
            id: body

            x: 14
            y: 11
            width: card.width - 56
            spacing: 3

            Label {
                width: parent.width
                color: Theme.muted
                font.pixelSize: 10
                text: (card.withApp ? card.info.appName + "  ·  " : "") + root.ago(card.info.time)
            }

            Label {
                width: parent.width
                font.pixelSize: 13
                font.weight: Font.DemiBold
                text: card.info.summary
            }

            Label {
                width: parent.width
                visible: text !== ""
                wrapMode: Text.Wrap
                maximumLineCount: 4
                lineHeight: 1.15
                color: Theme.subtext
                font.pixelSize: 12
                text: card.info.body
            }
        }

        Close {
            anchors.right: parent.right
            anchors.rightMargin: 10
            y: 10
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

            Badge {
                id: appIcon

                x: 4
                anchors.verticalCenter: parent.verticalCenter
                entry: group.entries[0]
                size: 16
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

    view: Column {
        spacing: 6

        Item {
            width: parent.width
            height: live.implicitHeight
            visible: root.notification !== null

            Row {
                id: live

                width: parent.width
                spacing: 10

                Badge {
                    entry: root.notification
                    size: 36
                }

                Column {
                    width: parent.width - 46
                    spacing: 1
                    anchors.verticalCenter: parent.verticalCenter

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

                    Item {
                        id: level

                        readonly property var value: root.notification?.hints?.value

                        width: parent.width
                        height: 12
                        visible: value !== undefined

                        Rectangle {
                            anchors.bottom: parent.bottom
                            width: parent.width
                            height: 4
                            radius: 2
                            color: Theme.track

                            Rectangle {
                                width: parent.width * Math.max(0, Math.min(100, level.value ?? 0)) / 100
                                height: parent.height
                                radius: 2
                                color: root.toneOf(root.notification)
                            }
                        }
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
            leftPadding: 46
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
            spacing: 10
            visible: root.notification === null

            Item {
                width: parent.width
                height: 26

                Label {
                    x: 4
                    anchors.verticalCenter: parent.verticalCenter
                    font.pixelSize: 14
                    font.weight: Font.DemiBold
                    text: "Notifications"
                }

                Row {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 6

                    Chip {
                        glyph: Notifs.dnd ? 0xF009B : 0xF009A
                        text: "Do not disturb"
                        checked: Notifs.dnd
                        onToggled: Notifs.dnd = !Notifs.dnd
                    }

                    Chip {
                        glyph: 0xF0C99
                        text: "By app"
                        checked: Notifs.grouped
                        onToggled: Notifs.grouped = !Notifs.grouped
                    }

                    Chip {
                        visible: Notifs.history.length > 0
                        glyph: 0xF045A
                        text: "Clear all"
                        onToggled: Notifs.clear()
                    }
                }
            }

            Item {
                width: parent.width
                height: 88
                visible: Notifs.history.length === 0

                Column {
                    anchors.centerIn: parent
                    spacing: 6

                    Glyph {
                        anchors.horizontalCenter: parent.horizontalCenter
                        color: Theme.muted
                        font.pixelSize: 22
                        code: Notifs.dnd ? 0xF009B : 0xF009C
                    }

                    Label {
                        anchors.horizontalCenter: parent.horizontalCenter
                        color: Theme.muted
                        text: Notifs.dnd ? "No notifications  ·  holding new ones" : "No notifications"
                    }
                }
            }

            Scroller {
                id: scroller

                width: parent.width
                height: Math.min(list.implicitHeight, 460)
                visible: Notifs.history.length > 0
                contentHeight: list.implicitHeight

                Behavior on height {
                    Spring {
                        calm: true
                    }
                }

                Column {
                    id: list

                    width: scroller.width
                    spacing: 8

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
}
