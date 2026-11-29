import QtQuick
import Quickshell
import Quickshell.Io
import qs

// The time and date. Hovering shows the picked day's events, today unless a
// day was picked in the month the click opens.
BarItem {
    id: root

    property date shown: new Date()
    property date selected: new Date()
    property var monthEvents: []

    readonly property date today: clock.date
    readonly property int firstDay: Qt.locale().firstDayOfWeek % 7
    readonly property var days: {
        const first = new Date(shown.getFullYear(), shown.getMonth(), 1);
        const offset = (first.getDay() - firstDay + 7) % 7;
        return Array.from({
            length: 42
        }, (_, i) => new Date(first.getFullYear(), first.getMonth(), 1 - offset + i));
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
        if (!Agenda.available || month.running)
            return;
        const last = root.days[root.days.length - 1];
        month.command = [Config.agenda, "events", Qt.formatDate(root.days[0], "yyyy-MM-dd"), Qt.formatDate(new Date(last.getFullYear(), last.getMonth(), last.getDate() + 1), "yyyy-MM-dd")];
        month.running = true;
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

    name: "clock"
    viewWidth: 294

    onShownChanged: loadMonth()
    onCurrentChanged: if (current && !pinned) {
        root.shown = new Date();
        root.selected = new Date();
        root.loadMonth();
    }

    component Round: Rectangle {
        id: round

        property int glyph

        signal tapped

        width: 26
        height: 26
        radius: 13
        color: roundHover.hovered ? Theme.hover : "transparent"

        Glyph {
            anchors.centerIn: parent
            color: Theme.subtext
            font.pixelSize: 15
            code: round.glyph
        }

        HoverHandler {
            id: roundHover

            cursorShape: Qt.PointingHandCursor
        }

        TapHandler {
            onTapped: round.tapped()
        }
    }

    SystemClock {
        id: clock

        precision: SystemClock.Minutes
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

    Label {
        anchors.verticalCenter: parent.verticalCenter
        color: Theme.subtext
        font.pixelSize: 12
        font.weight: Font.Medium
        text: Qt.formatDate(clock.date, "ddd d MMM")
    }

    Label {
        anchors.verticalCenter: parent.verticalCenter
        font.weight: Font.DemiBold
        font.features: {
            "tnum": 1
        }
        text: Qt.formatTime(clock.date, "HH:mm")
    }

    peek: Column {
        readonly property var events: root.eventsOn(root.selected)

        spacing: 4

        Label {
            width: parent.width
            leftPadding: 4
            font.pixelSize: 15
            font.weight: Font.DemiBold
            text: root.sameDay(root.selected, root.today) ? Qt.formatDate(root.today, "dddd d MMMM") : Qt.formatDate(root.selected, "dddd d MMMM yyyy")
        }

        Label {
            leftPadding: 4
            bottomPadding: 2
            visible: parent.events.length === 0
            color: Theme.muted
            font.pixelSize: 12
            text: Agenda.available ? "No events" : "No calendars"
        }

        Repeater {
            model: parent.events

            Row {
                required property var modelData

                width: parent.width
                leftPadding: 4
                spacing: 10

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 3
                    height: 14
                    radius: 1.5
                    color: Theme.accent
                }

                Label {
                    width: 46
                    color: Theme.subtext
                    font.pixelSize: 12
                    font.features: {
                        "tnum": 1
                    }
                    text: parent.modelData.allDay ? "all day" : Qt.formatTime(new Date(parent.modelData.start), "HH:mm")
                }

                Label {
                    width: parent.width - 80
                    font.pixelSize: 12
                    text: parent.modelData.title
                }
            }
        }
    }

    panel: FocusScope {
        id: calendar

        height: grid.y + grid.height
        focus: true

        Keys.onLeftPressed: root.pick(-1)
        Keys.onRightPressed: root.pick(1)
        Keys.onUpPressed: root.pick(-7)
        Keys.onDownPressed: root.pick(7)

        Label {
            x: 4
            height: 26
            verticalAlignment: Text.AlignVCenter
            font.weight: Font.DemiBold
            text: Qt.formatDate(root.shown, "MMMM yyyy")
        }

        Row {
            anchors.right: parent.right

            Round {
                glyph: 0xF0141
                onTapped: root.page(-1)
            }

            Round {
                glyph: 0xF0142
                onTapped: root.page(1)
            }
        }

        Grid {
            id: grid

            y: 32
            columns: 7

            Repeater {
                model: 7

                Text {
                    required property int index

                    width: calendar.width / 7
                    height: 20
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
                    readonly property bool isToday: root.sameDay(modelData, root.today)
                    readonly property bool inMonth: modelData.getMonth() === root.shown.getMonth()
                    readonly property bool picked: root.sameDay(modelData, root.selected)
                    readonly property bool busy: root.eventsOn(modelData).length > 0

                    width: calendar.width / 7
                    height: 32

                    Rectangle {
                        anchors.centerIn: parent
                        width: 28
                        height: 28
                        radius: 14
                        color: cell.isToday ? Theme.accent : cellHover.hovered ? Theme.hover : "transparent"
                        border.width: cell.picked && !cell.isToday ? 1 : 0
                        border.color: Qt.rgba(1, 1, 1, 0.3)
                    }

                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.bottom: parent.bottom
                        width: 4
                        height: 4
                        radius: 2
                        visible: cell.busy
                        color: cell.inMonth ? Theme.subtext : Theme.muted
                    }

                    HoverHandler {
                        id: cellHover

                        cursorShape: Qt.PointingHandCursor
                    }

                    TapHandler {
                        onTapped: root.selected = cell.modelData
                    }

                    Text {
                        anchors.centerIn: parent
                        color: cell.isToday ? Theme.black : cell.inMonth ? Theme.text : Theme.muted
                        font.family: Theme.font
                        font.pixelSize: 12
                        font.weight: cell.isToday ? Font.DemiBold : Font.Normal
                        font.features: {
                            "tnum": 1
                        }
                        text: cell.modelData.getDate()
                    }
                }
            }
        }
    }
}
