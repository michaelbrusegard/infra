import QtQuick
import Quickshell
import Quickshell.Io

// The month with the picked day's events, and the notifications that went by
// unseen.
Column {
    id: root

    property bool open: false
    property date shown: new Date()
    property date selected: new Date()
    property var monthEvents: []

    readonly property date today: clock.date
    readonly property int firstDay: Qt.locale().firstDayOfWeek % 7
    readonly property var days: {
        const first = new Date(shown.getFullYear(), shown.getMonth(), 1);
        const offset = (first.getDay() - firstDay + 7) % 7;
        const start = new Date(first.getFullYear(), first.getMonth(), 1 - offset);
        return Array.from({
            length: 42
        }, (_, i) => new Date(start.getFullYear(), start.getMonth(), start.getDate() + i));
    }

    function sameDay(a, b) {
        return a.getFullYear() === b.getFullYear() && a.getMonth() === b.getMonth() && a.getDate() === b.getDate();
    }

    function eventsOn(day) {
        const start = new Date(day.getFullYear(), day.getMonth(), day.getDate());
        const end = new Date(start.getFullYear(), start.getMonth(), start.getDate() + 1);
        return root.monthEvents.filter(e => {
            const from = new Date(e.start);
            const to = new Date(e.end);
            return e.allDay ? from < end && to > start : from >= start && from < end;
        });
    }

    function loadMonth() {
        if (!Agenda.available || !root.open)
            return;
        const last = root.days[root.days.length - 1];
        month.command = [Config.agenda, "events", Qt.formatDate(root.days[0], "yyyy-MM-dd"), Qt.formatDate(new Date(last.getFullYear(), last.getMonth(), last.getDate() + 1), "yyyy-MM-dd")];
        month.running = true;
    }

    onShownChanged: loadMonth()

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

    function iconFor(entry) {
        if (entry.image !== "")
            return entry.image;
        if (entry.appIcon !== "")
            return Quickshell.iconPath(entry.appIcon, true);
        DesktopEntries.applications.values;
        const desktop = DesktopEntries.heuristicLookup(entry.desktopEntry || entry.appName);
        return desktop ? Quickshell.iconPath(desktop.icon, true) : "";
    }

    onOpenChanged: if (open) {
        root.shown = new Date();
        root.selected = new Date();
        Notifs.unseen = 0;
        root.forceActiveFocus();
        root.loadMonth();
    }

    Process {
        id: month

        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    root.monthEvents = JSON.parse(text);
                } catch (e) {
                    root.monthEvents = [];
                }
            }
        }
    }

    // The arrows move the picked day, and the month follows it.
    function pick(days) {
        root.selected = new Date(root.selected.getFullYear(), root.selected.getMonth(), root.selected.getDate() + days);
        if (root.selected.getMonth() !== root.shown.getMonth() || root.selected.getFullYear() !== root.shown.getFullYear())
            root.shown = new Date(root.selected.getFullYear(), root.selected.getMonth(), 1);
    }

    // The month buttons pick the first of the month, so the arrows carry on
    // from there.
    function page(months) {
        root.selected = new Date(root.shown.getFullYear(), root.shown.getMonth() + months, 1);
        root.shown = root.selected;
    }

    Keys.onLeftPressed: root.pick(-1)
    Keys.onRightPressed: root.pick(1)
    Keys.onUpPressed: root.pick(-7)
    Keys.onDownPressed: root.pick(7)

    width: 340
    spacing: 12

    SystemClock {
        id: clock

        precision: SystemClock.Minutes
    }

    component Round: Rectangle {
        id: round

        property int glyph
        signal tapped

        width: 28
        height: 28
        radius: 14
        color: roundHover.hovered ? Qt.rgba(1, 1, 1, 0.1) : "transparent"

        Text {
            anchors.centerIn: parent
            color: Theme.subtext
            font.family: Theme.iconFont
            font.pixelSize: 15
            text: Theme.glyph(round.glyph)
        }

        HoverHandler {
            id: roundHover

            cursorShape: Qt.PointingHandCursor
        }

        TapHandler {
            onTapped: round.tapped()
        }
    }

    Item {
        width: root.width
        height: 28

        Text {
            anchors.left: parent.left
            anchors.leftMargin: 6
            anchors.verticalCenter: parent.verticalCenter
            color: Theme.text
            font.family: Theme.font
            font.pixelSize: 15
            font.weight: Font.DemiBold
            text: Qt.formatDate(root.shown, "MMMM yyyy")
        }

        Row {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter

            Round {
                glyph: 0xF0141
                onTapped: root.page(-1)
            }

            Round {
                glyph: 0xF0142
                onTapped: root.page(1)
            }
        }
    }

    Grid {
        columns: 7

        Repeater {
            model: 7

            Text {
                required property int index

                width: root.width / 7
                height: 22
                horizontalAlignment: Text.AlignHCenter
                color: Theme.muted
                font.family: Theme.mono
                font.pixelSize: 10
                text: Qt.locale().dayName((root.firstDay + index) % 7, Locale.ShortFormat).slice(0, 2).toLowerCase()
            }
        }

        Repeater {
            model: root.days

            Item {
                id: cell

                required property date modelData
                readonly property bool isToday: modelData.toDateString() === root.today.toDateString()
                readonly property bool inMonth: modelData.getMonth() === root.shown.getMonth()
                readonly property bool picked: root.sameDay(modelData, root.selected)
                readonly property bool busy: root.eventsOn(modelData).length > 0

                width: root.width / 7
                height: 34

                Rectangle {
                    anchors.centerIn: parent
                    width: 30
                    height: 30
                    radius: 15
                    color: cell.isToday ? Theme.accent : "transparent"
                    border.width: cell.picked && !cell.isToday ? 1 : 0
                    border.color: Qt.rgba(1, 1, 1, 0.3)
                }

                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 1
                    width: 4
                    height: 4
                    radius: 2
                    visible: cell.busy
                    color: cell.inMonth ? Theme.subtext : Theme.muted
                }

                TapHandler {
                    onTapped: root.selected = cell.modelData
                }

                Text {
                    anchors.centerIn: parent
                    color: cell.isToday ? Theme.black : cell.inMonth ? Theme.text : Theme.muted
                    font.family: Theme.font
                    font.pixelSize: 13
                    font.weight: cell.isToday ? Font.DemiBold : Font.Normal
                    font.features: {
                        "tnum": 1
                    }
                    text: cell.modelData.getDate()
                }
            }
        }
    }

    Column {
        id: agenda

        readonly property var events: root.eventsOn(root.selected)

        width: root.width
        spacing: 4
        visible: Agenda.available

        Text {
            leftPadding: 6
            color: Theme.muted
            font.family: Theme.mono
            font.pixelSize: 10
            text: (root.sameDay(root.selected, root.today) ? "today" : Qt.formatDate(root.selected, "dddd d MMMM").toLowerCase())
        }

        Text {
            leftPadding: 6
            visible: agenda.events.length === 0
            color: Theme.muted
            font.family: Theme.font
            font.pixelSize: 12
            text: "No events"
        }

        Repeater {
            model: agenda.events

            Row {
                required property var modelData

                width: agenda.width
                leftPadding: 6
                spacing: 10

                Text {
                    width: 52
                    color: Theme.subtext
                    font.family: Theme.font
                    font.pixelSize: 12
                    font.features: {
                        "tnum": 1
                    }
                    text: parent.modelData.allDay ? "all day" : Qt.formatTime(new Date(parent.modelData.start), "HH:mm")
                }

                Text {
                    width: agenda.width - 74
                    elide: Text.ElideRight
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 12
                    text: parent.modelData.title
                }
            }
        }
    }

    Rectangle {
        width: root.width
        height: 1
        color: Theme.line
    }

    Item {
        width: root.width
        height: 24

        Text {
            anchors.left: parent.left
            anchors.leftMargin: 6
            anchors.verticalCenter: parent.verticalCenter
            color: Theme.text
            font.family: Theme.font
            font.pixelSize: 13
            font.weight: Font.DemiBold
            text: Notifs.dnd ? "Notifications · do not disturb" : "Notifications"
        }

        Text {
            anchors.right: parent.right
            anchors.rightMargin: 6
            anchors.verticalCenter: parent.verticalCenter
            visible: Notifs.history.length > 0
            color: clearHover.hovered ? Theme.text : Theme.subtext
            font.family: Theme.font
            font.pixelSize: 12
            text: "Clear"

            HoverHandler {
                id: clearHover

                cursorShape: Qt.PointingHandCursor
            }

            TapHandler {
                onTapped: Notifs.clear()
            }
        }
    }

    Text {
        width: root.width
        height: 56
        visible: Notifs.history.length === 0
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        color: Theme.muted
        font.family: Theme.font
        font.pixelSize: 13
        text: "Nothing new"
    }

    Flickable {
        width: root.width
        height: Math.min(list.implicitHeight, 330)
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

                Rectangle {
                    id: entry

                    required property var modelData

                    width: list.width
                    height: body.implicitHeight + 20
                    radius: 14
                    color: Qt.rgba(1, 1, 1, 0.05)

                    HoverHandler {
                        id: entryHover
                    }

                    Image {
                        id: icon

                        x: 10
                        y: 10
                        width: 28
                        height: 28
                        sourceSize.width: 56
                        sourceSize.height: 56
                        fillMode: Image.PreserveAspectCrop
                        source: root.iconFor(entry.modelData)
                    }

                    Column {
                        id: body

                        x: icon.x + icon.width + 10
                        y: 10
                        width: entry.width - x - 34
                        spacing: 1

                        Text {
                            width: parent.width
                            elide: Text.ElideRight
                            color: Theme.muted
                            font.family: Theme.font
                            font.pixelSize: 11
                            text: entry.modelData.appName + "  ·  " + root.ago(entry.modelData.time)
                        }

                        Text {
                            width: parent.width
                            elide: Text.ElideRight
                            color: Theme.text
                            font.family: Theme.font
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                            text: entry.modelData.summary
                        }

                        Text {
                            width: parent.width
                            visible: text !== ""
                            wrapMode: Text.Wrap
                            maximumLineCount: 2
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                            color: Theme.subtext
                            font.family: Theme.font
                            font.pixelSize: 12
                            text: entry.modelData.body
                        }
                    }

                    Round {
                        anchors.right: parent.right
                        anchors.rightMargin: 4
                        y: 4
                        width: 24
                        height: 24
                        glyph: 0xF0156
                        opacity: entryHover.hovered ? 1 : 0
                        onTapped: Notifs.remove(entry.modelData.key)
                    }
                }
            }
        }
    }
}
