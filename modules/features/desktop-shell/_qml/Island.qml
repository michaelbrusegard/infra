import QtQuick
import Quickshell
import Quickshell.Services.Notifications
import Quickshell.Widgets

Item {
    id: root

    required property bool focusedScreen

    property bool osdVisible: false
    readonly property var flow: Session.polkit.flow
    readonly property bool wantsKeyboard: mode === "polkit"
    readonly property string mode: {
        if (focusedScreen && Session.polkit.isActive && flow)
            return "polkit";
        if (osdVisible)
            return "osd";
        if (focusedScreen && Notifs.current)
            return "notification";
        if (Media.active && hover.hovered)
            return "media";
        if (Media.active)
            return "playing";
        return "idle";
    }
    readonly property var sizes: ({
            idle: Qt.size(124, Theme.pill),
            playing: Qt.size(228, Theme.pill),
            osd: Qt.size(272, Theme.pill),
            notification: Qt.size(392, Math.max(68, notificationBody.implicitHeight + 28)),
            media: Qt.size(392, 124),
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

    Timer {
        id: osdTimer

        interval: 1500
        onTriggered: root.osdVisible = false
    }

    Timer {
        interval: {
            const notification = Notifs.current;
            if (!notification)
                return 5000;
            return notification.expireTimeout > 0 ? notification.expireTimeout : 5000;
        }
        running: root.mode === "notification" && Notifs.current?.urgency !== NotificationUrgency.Critical && !hover.hovered
        onTriggered: Notifs.current?.expire()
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
        }

        Fade {
            when: "playing"

            Row {
                anchors.fill: parent
                anchors.leftMargin: 4
                anchors.rightMargin: 13
                spacing: 9

                ClippingRectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 20
                    height: 20
                    radius: 10
                    color: Theme.raised

                    Image {
                        anchors.fill: parent
                        sourceSize.width: 40
                        sourceSize.height: 40
                        fillMode: Image.PreserveAspectCrop
                        source: Media.player?.trackArtUrl ?? ""
                    }
                }

                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 20 - bars.width - parent.spacing * 2
                    font.pixelSize: 12
                    text: Media.player?.trackTitle ?? ""
                }

                Bars {
                    id: bars

                    anchors.verticalCenter: parent.verticalCenter
                    playing: Media.player?.isPlaying ?? false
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
                }
            }

            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                onClicked: mouse => mouse.button === Qt.LeftButton ? Notifs.invokeCurrent() : Notifs.dismissCurrent()
            }
        }

        Fade {
            when: "media"

            Timer {
                interval: 1000
                repeat: true
                running: root.mode === "media" && (Media.player?.isPlaying ?? false)
                onTriggered: Media.player?.positionChanged()
            }

            Row {
                anchors.fill: parent
                anchors.margins: 16
                spacing: 16

                ClippingRectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 92
                    height: 92
                    radius: 16
                    color: Theme.raised

                    Image {
                        anchors.fill: parent
                        sourceSize.width: 184
                        sourceSize.height: 184
                        fillMode: Image.PreserveAspectCrop
                        source: Media.player?.trackArtUrl ?? ""
                    }
                }

                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 92 - parent.spacing
                    spacing: 5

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
                        width: 1
                        height: 2
                    }

                    Rectangle {
                        width: parent.width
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

                    Item {
                        width: parent.width
                        height: 14

                        Label {
                            anchors.left: parent.left
                            color: Theme.muted
                            font.pixelSize: 10
                            font.features: {
                                "tnum": 1
                            }
                            text: root.time(Media.player?.position ?? 0)
                        }

                        Label {
                            anchors.right: parent.right
                            color: Theme.muted
                            font.pixelSize: 10
                            font.features: {
                                "tnum": 1
                            }
                            text: "-" + root.time(Math.max(0, (Media.player?.length ?? 0) - (Media.player?.position ?? 0)))
                        }
                    }

                    Row {
                        anchors.horizontalCenter: parent.horizontalCenter
                        spacing: 32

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
