import QtQuick
import Quickshell
import Quickshell.Services.Notifications
import Quickshell.Widgets

Item {
    id: root

    required property bool focusedScreen

    property bool osdVisible: false
    property bool peeking: false
    property bool hoverOpen: false
    readonly property var flow: Session.polkit.flow
    readonly property bool wantsKeyboard: mode === "polkit"
    readonly property string mode: {
        if (focusedScreen && Session.polkit.isActive && flow)
            return "polkit";
        if (osdVisible)
            return "osd";
        if (focusedScreen && Notifs.current)
            return "notification";
        if (hoverOpen)
            return "dashboard";
        if (Recorder.recording)
            return "recording";
        if (Media.active && peeking)
            return "peek";
        if (Countdown.running)
            return "timer";
        if (Agenda.next)
            return "event";
        if (Media.active)
            return "playing";
        return "idle";
    }
    readonly property var sizes: ({
            idle: Qt.size(96, Theme.pill),
            playing: Qt.size(176, Theme.pill),
            peek: Qt.size(320, 60),
            recording: Qt.size(132, Theme.pill),
            timer: Qt.size(Math.max(132, timerRow.implicitWidth + 28), Theme.pill),
            event: Qt.size(Math.min(340, eventRow.implicitWidth + 28), Theme.pill),
            osd: Qt.size(272, Theme.pill),
            notification: Qt.size(392, Math.max(68, notificationBody.implicitHeight + 28)),
            dashboard: Qt.size(424, dashboard.implicitHeight + 32),
            polkit: Qt.size(392, 156)
        })

    function time(seconds) {
        const s = Math.floor(seconds);
        return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0");
    }

    implicitWidth: shape.width
    implicitHeight: shape.height

    Connections {
        target: Osd

        function onSerialChanged() {
            if (!root.focusedScreen)
                return;
            root.osdVisible = true;
            osdTimer.restart();
        }
    }

    readonly property string track: (Media.player?.trackTitle ?? "") + "\n" + (Media.player?.trackArtist ?? "")

    onTrackChanged: if (Media.player?.trackTitle) {
        root.peeking = true;
        peekTimer.restart();
    }

    Timer {
        id: osdTimer

        interval: 1500
        onTriggered: root.osdVisible = false
    }

    Timer {
        id: peekTimer

        interval: 3500
        onTriggered: root.peeking = false
    }

    Timer {
        interval: {
            const notification = Notifs.current;
            if (!notification)
                return 5000;
            return notification.expireTimeout > 0 ? notification.expireTimeout : 5000;
        }
        running: root.mode === "notification" && Notifs.current?.urgency !== NotificationUrgency.Critical && !hover.hovered
        onTriggered: Notifs.expireCurrent()
    }

    Timer {
        interval: 1000
        repeat: true
        running: root.mode === "dashboard" && (Media.player?.isPlaying ?? false)
        onTriggered: Media.player?.positionChanged()
    }

    SystemClock {
        id: clock

        precision: SystemClock.Minutes
    }

    SystemClock {
        id: seconds

        enabled: root.mode === "recording"
        precision: SystemClock.Seconds
    }

    component Fade: Item {
        required property string when

        anchors.fill: parent
        opacity: root.mode === when ? 1 : 0
        visible: opacity > 0
        scale: root.mode === when ? 1 : 0.96

        Behavior on opacity {
            NumberAnimation {
                duration: 220
                easing.type: Easing.OutCubic
            }
        }

        Behavior on scale {
            NumberAnimation {
                duration: Theme.smooth
                easing.type: Easing.OutCubic
            }
        }
    }

    component Label: Text {
        color: Theme.text
        font.family: Theme.font
        font.pixelSize: 13
        elide: Text.ElideRight
    }

    component Clock: Label {
        font.weight: Font.DemiBold
        font.features: {
            "tnum": 1
        }
        text: Qt.formatTime(clock.date, "HH:mm")
    }

    component Art: ClippingRectangle {
        color: Theme.raised

        Image {
            anchors.fill: parent
            sourceSize.width: parent.width * 2
            sourceSize.height: parent.height * 2
            fillMode: Image.PreserveAspectCrop
            source: Media.player?.trackArtUrl ?? ""
        }
    }

    component Tile: Column {
        property string label
        property string value
        property real level: -1
        property color tint: Theme.text

        spacing: 3

        Text {
            color: Theme.muted
            font.family: Theme.mono
            font.pixelSize: 10
            text: parent.label
        }

        Label {
            color: parent.tint
            font.pixelSize: 17
            font.weight: Font.DemiBold
            font.features: {
                "tnum": 1
            }
            text: parent.value
        }

        Rectangle {
            width: parent.width
            height: 3
            radius: 1.5
            color: Qt.rgba(1, 1, 1, 0.1)
            visible: parent.level >= 0

            Rectangle {
                width: parent.width * Math.max(0, Math.min(1, parent.parent.level))
                height: parent.height
                radius: parent.radius
                color: parent.parent.tint

                Behavior on width {
                    NumberAnimation {
                        duration: 600
                        easing.type: Easing.OutCubic
                    }
                }
            }
        }
    }

    Rectangle {
        id: shape

        readonly property size target: root.sizes[root.mode]

        anchors.horizontalCenter: parent.horizontalCenter
        width: target.width
        height: target.height
        radius: Math.min(height / 2, 24)
        color: Theme.black
        border.width: 1
        border.color: Theme.line
        clip: true

        Behavior on width {
            NumberAnimation {
                duration: Theme.smooth + 60
                easing.type: Easing.OutBack
                easing.overshoot: Theme.overshoot
            }
        }

        Behavior on height {
            NumberAnimation {
                duration: Theme.smooth + 60
                easing.type: Easing.OutBack
                easing.overshoot: Theme.overshoot
            }
        }

        Behavior on radius {
            NumberAnimation {
                duration: Theme.smooth
                easing.type: Easing.OutCubic
            }
        }

        HoverHandler {
            id: hover

            onHoveredChanged: {
                if (hovered)
                    hoverDelay.restart();
                else {
                    hoverDelay.stop();
                    root.hoverOpen = false;
                }
            }
        }

        // A short delay keeps the dashboard from opening as the pointer
        // passes over the island.
        Timer {
            id: hoverDelay

            interval: 150
            onTriggered: root.hoverOpen = true
        }

        Fade {
            when: "idle"

            Clock {
                anchors.centerIn: parent
            }
        }

        Fade {
            when: "playing"

            Art {
                anchors.left: parent.left
                anchors.leftMargin: 4
                anchors.verticalCenter: parent.verticalCenter
                width: 20
                height: 20
                radius: 10
            }

            Clock {
                anchors.centerIn: parent
            }

            Bars {
                anchors.right: parent.right
                anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                playing: Media.player?.isPlaying ?? false
            }
        }

        Fade {
            when: "recording"

            Row {
                anchors.centerIn: parent
                spacing: 10

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 9
                    height: 9
                    radius: 4.5
                    color: Theme.red

                    SequentialAnimation on opacity {
                        running: root.mode === "recording"
                        loops: Animation.Infinite

                        NumberAnimation {
                            to: 0.35
                            duration: 700
                            easing.type: Easing.InOutSine
                        }

                        NumberAnimation {
                            to: 1
                            duration: 700
                            easing.type: Easing.InOutSine
                        }
                    }
                }

                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    font.weight: Font.DemiBold
                    font.features: {
                        "tnum": 1
                    }
                    text: root.time(Math.max(0, seconds.date - Recorder.started) / 1000)
                }
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: Recorder.stop()
            }
        }

        Fade {
            when: "timer"

            Row {
                id: timerRow

                anchors.centerIn: parent
                spacing: 8

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    color: Theme.accent
                    font.family: Theme.iconFont
                    font.pixelSize: 14
                    text: Theme.glyph(0xF13AB)
                }

                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: Countdown.label !== ""
                    width: Math.min(implicitWidth, 160)
                    color: Theme.subtext
                    text: Countdown.label
                }

                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    font.weight: Font.DemiBold
                    font.features: {
                        "tnum": 1
                    }
                    text: Countdown.format(Countdown.remaining)
                }
            }
        }

        Fade {
            when: "event"

            Row {
                id: eventRow

                readonly property real minutes: Agenda.next ? Math.round((Date.parse(Agenda.next.start) - clock.date) / 60000) : 0

                anchors.centerIn: parent
                spacing: 8

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    color: Theme.accent
                    font.family: Theme.iconFont
                    font.pixelSize: 14
                    text: Theme.glyph(0xF16E1)
                }

                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(implicitWidth, 220)
                    font.weight: Font.DemiBold
                    text: Agenda.next?.title ?? ""
                }

                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    color: Theme.subtext
                    font.features: {
                        "tnum": 1
                    }
                    text: eventRow.minutes > 0 ? "in " + eventRow.minutes + "m" : "now"
                }
            }
        }

        Fade {
            when: "peek"

            Row {
                anchors.fill: parent
                anchors.margins: 10
                spacing: 12

                Art {
                    width: 40
                    height: 40
                    radius: 10
                }

                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 40 - peekBars.width - parent.spacing * 2
                    spacing: 1

                    Label {
                        width: parent.width
                        font.weight: Font.DemiBold
                        text: Media.player?.trackTitle ?? ""
                    }

                    Label {
                        width: parent.width
                        color: Theme.subtext
                        font.pixelSize: 12
                        text: Media.player?.trackArtist ?? ""
                    }
                }

                Bars {
                    id: peekBars

                    anchors.verticalCenter: parent.verticalCenter
                    playing: Media.player?.isPlaying ?? false
                }
            }
        }

        Fade {
            when: "dashboard"

            Column {
                id: dashboard

                x: 16
                y: 16
                width: parent.width - 32
                spacing: 14

                Row {
                    width: parent.width
                    spacing: 14
                    visible: Media.active

                    Art {
                        width: 56
                        height: 56
                        radius: 12
                    }

                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - 56 - controls.width - parent.spacing * 2
                        spacing: 2

                        Label {
                            width: parent.width
                            font.weight: Font.DemiBold
                            text: Media.player?.trackTitle ?? ""
                        }

                        Label {
                            width: parent.width
                            color: Theme.subtext
                            font.pixelSize: 12
                            text: Media.player?.trackArtist ?? ""
                        }

                        Item {
                            width: parent.width
                            height: 16

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                x: elapsed.width + 6
                                width: parent.width - elapsed.width - remaining.width - 12
                                height: 3
                                radius: 1.5
                                color: Qt.rgba(1, 1, 1, 0.12)

                                Rectangle {
                                    readonly property real length: Media.player?.length ?? 0

                                    width: length > 0 ? parent.width * Math.min(1, (Media.player?.position ?? 0) / length) : 0
                                    height: parent.height
                                    radius: parent.radius
                                    color: Theme.text
                                }
                            }

                            Label {
                                id: elapsed

                                anchors.verticalCenter: parent.verticalCenter
                                color: Theme.muted
                                font.pixelSize: 10
                                font.features: {
                                    "tnum": 1
                                }
                                text: root.time(Media.player?.position ?? 0)
                            }

                            Label {
                                id: remaining

                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                color: Theme.muted
                                font.pixelSize: 10
                                font.features: {
                                    "tnum": 1
                                }
                                text: "-" + root.time(Math.max(0, (Media.player?.length ?? 0) - (Media.player?.position ?? 0)))
                            }
                        }
                    }

                    Row {
                        id: controls

                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 16

                        Repeater {
                            model: [
                                {
                                    glyph: 0xF04AE,
                                    act: () => Media.player?.previous()
                                },
                                {
                                    glyph: Media.player?.isPlaying ? 0xF03E4 : 0xF040A,
                                    act: () => Media.player?.togglePlaying()
                                },
                                {
                                    glyph: 0xF04AD,
                                    act: () => Media.player?.next()
                                }
                            ]

                            Text {
                                required property var modelData

                                color: Theme.text
                                font.family: Theme.iconFont
                                font.pixelSize: 18
                                text: Theme.glyph(modelData.glyph)

                                MouseArea {
                                    anchors.fill: parent
                                    anchors.margins: -6
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: parent.modelData.act()
                                }
                            }
                        }
                    }
                }

                Rectangle {
                    width: parent.width
                    height: 1
                    color: Theme.line
                    visible: Media.active
                }

                Row {
                    id: tiles

                    readonly property real tileWidth: (width - spacing * 3) / 4

                    width: parent.width
                    spacing: 14

                    Tile {
                        width: tiles.tileWidth
                        label: "cpu"
                        value: Math.round(SysInfo.cpu * 100) + "%"
                        level: SysInfo.cpu
                    }

                    Tile {
                        width: tiles.tileWidth
                        label: "memory"
                        value: SysInfo.memoryUsedGb.toFixed(1) + " GB"
                        level: SysInfo.memory
                    }

                    Tile {
                        width: tiles.tileWidth
                        label: "gpu"
                        value: SysInfo.gpu >= 0 ? Math.round(SysInfo.gpu * 100) + "%" : "–"
                        level: SysInfo.gpu
                    }

                    Tile {
                        width: tiles.tileWidth
                        label: "temp"
                        value: Math.round(SysInfo.temperature) + "°"
                        level: (SysInfo.temperature - 30) / 70
                        tint: SysInfo.temperature >= 85 ? Theme.red : SysInfo.temperature >= 75 ? Theme.yellow : Theme.text
                    }
                }

                Item {
                    width: parent.width
                    height: 16

                    Row {
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 12

                        Text {
                            color: Theme.subtext
                            font.family: Theme.mono
                            font.pixelSize: 11
                            text: Theme.glyph(0xF0045) + " " + SysInfo.rate(SysInfo.down)
                        }

                        Text {
                            color: Theme.subtext
                            font.family: Theme.mono
                            font.pixelSize: 11
                            text: Theme.glyph(0xF005D) + " " + SysInfo.rate(SysInfo.up)
                        }
                    }

                    Label {
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        color: Theme.subtext
                        font.pixelSize: 12
                        text: (Weather.ready ? Weather.description + "  " + Weather.low + "° / " + Weather.high + "°   " : "") + Qt.formatDate(clock.date, "dddd d MMMM")
                    }
                }
            }
        }

        Fade {
            when: "osd"

            Row {
                id: osd

                readonly property var info: {
                    switch (Osd.kind) {
                    case "brightness":
                        return {
                            glyph: 0xF00E0,
                            label: "",
                            level: Brightness.value
                        };
                    case "keyboard":
                        return {
                            glyph: 0xF030C,
                            label: "",
                            level: Brightness.keyboard
                        };
                    case "mic":
                        return {
                            glyph: Audio.micMuted ? 0xF036D : 0xF036C,
                            label: "Microphone",
                            value: Audio.micMuted ? "Off" : "On"
                        };
                    case "gaming":
                        return {
                            glyph: 0xF0297,
                            label: "Gaming mode",
                            value: Session.gaming ? "On" : "Off"
                        };
                    case "keepAwake":
                        return {
                            glyph: 0xF0176,
                            label: "Keep awake",
                            value: Session.keepAwake ? "On" : "Off"
                        };
                    case "dnd":
                        return {
                            glyph: 0xF009B,
                            label: "Do not disturb",
                            value: Notifs.dnd ? "On" : "Off"
                        };
                    default:
                        return {
                            glyph: Audio.muted ? 0xF0581 : 0xF057E,
                            label: "",
                            level: Audio.muted ? 0 : Audio.volume,
                            value: Audio.muted ? "Muted" : undefined
                        };
                    }
                }
                readonly property bool meter: info.level !== undefined

                anchors.fill: parent
                anchors.leftMargin: 14
                anchors.rightMargin: 14
                spacing: 12

                Text {
                    id: osdGlyph

                    anchors.verticalCenter: parent.verticalCenter
                    width: 16
                    horizontalAlignment: Text.AlignHCenter
                    color: osd.info.value === "Off" || osd.info.value === "Muted" ? Theme.muted : Theme.text
                    font.family: Theme.iconFont
                    font.pixelSize: 15
                    text: Theme.glyph(osd.info.glyph)
                }

                Item {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - osdGlyph.width - osdValue.width - parent.spacing * 2
                    height: parent.height

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width
                        height: 4
                        radius: 2
                        color: Qt.rgba(1, 1, 1, 0.12)
                        visible: osd.meter

                        Rectangle {
                            width: parent.width * Math.max(0, Math.min(1, osd.info.level ?? 0))
                            height: parent.height
                            radius: parent.radius
                            color: Theme.text

                            Behavior on width {
                                NumberAnimation {
                                    duration: Theme.fast
                                    easing.type: Easing.OutCubic
                                }
                            }
                        }
                    }

                    Label {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width
                        visible: !osd.meter
                        font.weight: Font.Medium
                        text: osd.info.label
                    }
                }

                Label {
                    id: osdValue

                    anchors.verticalCenter: parent.verticalCenter
                    width: 44
                    horizontalAlignment: Text.AlignRight
                    color: Theme.subtext
                    font.pixelSize: 12
                    font.features: {
                        "tnum": 1
                    }
                    text: osd.info.value ?? Math.round(osd.info.level * 100) + "%"
                }
            }
        }

        Fade {
            when: "notification"

            Row {
                anchors.fill: parent
                anchors.margins: 14
                spacing: 12

                ClippingRectangle {
                    anchors.top: parent.top
                    width: 40
                    height: 40
                    radius: 11
                    color: Theme.raised

                    Image {
                        anchors.fill: parent
                        sourceSize.width: 80
                        sourceSize.height: 80
                        fillMode: Image.PreserveAspectCrop
                        source: {
                            const notification = Notifs.current;
                            if (!notification)
                                return "";
                            if (notification.image !== "")
                                return notification.image;
                            if (notification.appIcon !== "")
                                return Quickshell.iconPath(notification.appIcon, true);
                            DesktopEntries.applications.values;
                            const entry = DesktopEntries.heuristicLookup(notification.desktopEntry || notification.appName);
                            return entry ? Quickshell.iconPath(entry.icon, true) : "";
                        }
                    }
                }

                Column {
                    id: notificationBody

                    width: parent.width - 40 - parent.spacing
                    spacing: 2

                    Row {
                        width: parent.width
                        spacing: 6

                        Label {
                            id: summary

                            width: Math.min(implicitWidth, parent.width - 40)
                            font.weight: Font.DemiBold
                            text: Notifs.current?.summary ?? ""
                        }

                        Label {
                            anchors.baseline: summary.baseline
                            color: Theme.muted
                            font.pixelSize: 11
                            text: Notifs.current?.appName ?? ""
                        }
                    }

                    Label {
                        width: parent.width
                        color: Theme.subtext
                        font.pixelSize: 12
                        lineHeight: 1.1
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        maximumLineCount: 2
                        text: Notifs.current?.body ?? ""
                        visible: text !== ""
                    }

                    Row {
                        readonly property var actions: (Notifs.current?.actions ?? []).filter(a => a.identifier !== "default")

                        topPadding: 6
                        spacing: 6
                        visible: actions.length > 0

                        Repeater {
                            model: parent.actions

                            Rectangle {
                                id: action

                                required property var modelData

                                width: actionLabel.implicitWidth + 24
                                height: 26
                                radius: 13
                                color: actionHover.hovered ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(1, 1, 1, 0.08)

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
                }
            }

            MouseArea {
                z: -1
                anchors.fill: parent
                acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                onClicked: mouse => mouse.button === Qt.LeftButton ? Notifs.invokeCurrent() : Notifs.dismissCurrent()
            }
        }

        Fade {
            when: "polkit"

            onVisibleChanged: if (visible) {
                secret.text = "";
                secret.forceActiveFocus();
            }

            Column {
                anchors.fill: parent
                anchors.margins: 16
                spacing: 10

                Label {
                    width: parent.width
                    font.weight: Font.DemiBold
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    text: root.flow?.message ?? ""
                }

                Rectangle {
                    width: parent.width
                    height: 36
                    radius: 18
                    color: Theme.raised
                    border.width: 1
                    border.color: root.flow?.failed ? Theme.red : Theme.line

                    TextInput {
                        id: secret

                        anchors.fill: parent
                        anchors.leftMargin: 16
                        anchors.rightMargin: 16
                        verticalAlignment: TextInput.AlignVCenter
                        echoMode: root.flow?.responseVisible ? TextInput.Normal : TextInput.Password
                        passwordCharacter: "•"
                        color: Theme.text
                        font.family: Theme.font
                        font.pixelSize: 14
                        clip: true
                        onAccepted: if (root.flow?.isResponseRequired) {
                            root.flow.submit(text);
                            text = "";
                        }
                        Keys.onEscapePressed: root.flow?.cancelAuthenticationRequest()
                    }

                    Label {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.leftMargin: 16
                        visible: secret.text === ""
                        color: Theme.muted
                        text: root.flow?.inputPrompt || "Password"
                    }
                }

                Label {
                    width: parent.width
                    color: root.flow?.supplementaryIsError || root.flow?.failed ? Theme.red : Theme.subtext
                    font.pixelSize: 12
                    text: root.flow?.failed ? "Wrong password" : root.flow?.supplementaryMessage ?? ""
                }
            }
        }
    }
}
