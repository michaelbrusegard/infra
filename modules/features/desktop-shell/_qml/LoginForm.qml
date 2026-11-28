import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower

// The lock screen and the greeter, laid out like DMS's: the date top left,
// status top right, the password beside the profile circle in the middle, a
// two-tone clock bottom right and power actions bottom left. "boot" picks up
// where the boot splash left off: the snowflake starts centred on black and
// settles into the profile circle as the wallpaper comes up.
Item {
    id: root

    property string intro: "lock"
    property bool leaving: false
    property bool busy: false
    property string message: ""
    property real progress: 0

    readonly property real settled: Math.max(0, Math.min(1, progress))
    readonly property real inset: 48
    readonly property real digitSize: Math.round(Math.min(height * 0.145, width * 0.09))
    property bool powerOpen: false

    signal submitted(string secret)

    function fail(text) {
        root.message = text;
        root.busy = false;
        input.text = "";
        failure.restart();
    }

    function reset() {
        root.message = "";
        root.busy = false;
        input.text = "";
        input.forceActiveFocus();
    }

    Component.onCompleted: {
        input.forceActiveFocus();
        enter.start();
    }

    SequentialAnimation {
        id: enter

        PauseAnimation {
            duration: root.intro === "boot" ? 350 : 0
        }

        NumberAnimation {
            target: root
            property: "progress"
            from: 0
            to: 1
            duration: root.intro === "boot" ? 1100 : 480
            easing.type: Easing.OutCubic
        }
    }

    component Divider: Rectangle {
        anchors.verticalCenter: parent?.verticalCenter
        width: 1
        height: 14
        color: Qt.rgba(1, 1, 1, 0.2)
    }

    component Glyph: Text {
        anchors.verticalCenter: parent?.verticalCenter
        color: Theme.text
        font.family: Theme.iconFont
        font.pixelSize: 16
    }

    component Digits: Text {
        font.family: Theme.font
        font.pixelSize: root.digitSize
        font.weight: Font.Normal
        font.letterSpacing: -root.digitSize * 0.02
        font.features: {
            "tnum": 1
        }
    }

    component Round: Rectangle {
        id: round

        property int glyph
        signal activated

        width: 48
        height: 48
        radius: 24
        color: tap.hovered ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(0, 0, 0, 0.45)
        border.width: 1
        border.color: Qt.rgba(1, 1, 1, 0.12)

        Behavior on color {
            ColorAnimation {
                duration: Theme.fast
            }
        }

        Text {
            anchors.centerIn: parent
            color: Theme.text
            font.family: Theme.iconFont
            font.pixelSize: 18
            text: Theme.glyph(round.glyph)
        }

        HoverHandler {
            id: tap

            cursorShape: Qt.PointingHandCursor
        }

        TapHandler {
            onTapped: round.activated()
        }
    }

    component Small: Text {
        color: "white"
        font.family: Theme.font
        font.pixelSize: 15
        font.weight: Font.Medium
    }

    Backdrop {
        anchors.fill: parent
        blurred: true
        scale: root.leaving ? 1.03 : 1 + 0.04 * (1 - root.settled)

        Behavior on scale {
            enabled: root.leaving

            NumberAnimation {
                duration: 320
                easing.type: Easing.InCubic
            }
        }
    }

    Rectangle {
        anchors.fill: parent
        color: Qt.rgba(0, 0, 0, 0.3)
    }

    Item {
        id: stage

        anchors.fill: parent
        opacity: (root.leaving ? 0 : 1) * root.settled

        Behavior on opacity {
            enabled: root.leaving

            NumberAnimation {
                duration: 260
                easing.type: Easing.OutCubic
            }
        }

        Text {
            x: root.inset
            y: root.inset - 4
            color: "white"
            font.family: Theme.font
            font.pixelSize: 21
            font.weight: Font.Medium
            text: Qt.formatDate(now.date, "ddd, d MMM")
        }

        Row {
            anchors.right: parent.right
            anchors.rightMargin: root.inset - 8
            y: root.inset - 22
            spacing: 14

            Row {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6
                visible: Weather.ready

                Glyph {
                    text: Theme.glyph(Weather.glyph)
                }

                Small {
                    anchors.verticalCenter: parent.verticalCenter
                    font.features: {
                        "tnum": 1
                    }
                    text: Weather.temperature + "°"
                }
            }

            Divider {
                visible: Weather.ready
            }

            Row {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6
                visible: Media.active

                Glyph {
                    font.pixelSize: 15
                    text: Theme.glyph(0xF075A)
                }

                Small {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(implicitWidth, 300)
                    elide: Text.ElideRight
                    text: Media.player?.trackTitle ?? ""
                }
            }

            Divider {
                visible: Media.active
            }

            Row {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6
                visible: UPower.displayDevice?.isLaptopBattery ?? false

                Glyph {
                    text: Theme.glyph(UPower.displayDevice?.state === UPowerDeviceState.Charging ? 0xF0084 : 0xF0079)
                }

                Small {
                    anchors.verticalCenter: parent.verticalCenter
                    font.features: {
                        "tnum": 1
                    }
                    text: Math.round((UPower.displayDevice?.percentage ?? 0) * 100) + "%"
                }
            }
        }

        Row {
            id: auth

            anchors.horizontalCenter: parent.horizontalCenter
            anchors.horizontalCenterOffset: field.shake
            y: (root.height - height) / 2
            spacing: 12

            Rectangle {
                id: avatar

                anchors.verticalCenter: parent.verticalCenter
                width: 56
                height: 56
                radius: 28
                color: Qt.rgba(0, 0, 0, 0.45)
                border.width: 1
                border.color: Qt.rgba(1, 1, 1, 0.12)
            }

            Rectangle {
                id: field

                property real shake: 0

                anchors.verticalCenter: parent.verticalCenter
                width: 310
                height: 56
                radius: 18
                color: Qt.rgba(0, 0, 0, 0.45)
                border.width: 1
                border.color: root.message !== "" ? Theme.red : input.activeFocus ? Qt.rgba(1, 1, 1, 0.24) : Qt.rgba(1, 1, 1, 0.12)

                Behavior on border.color {
                    ColorAnimation {
                        duration: Theme.fast
                    }
                }

                Rectangle {
                    id: badge

                    anchors.left: parent.left
                    anchors.leftMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    width: 34
                    height: 34
                    radius: 10
                    color: Qt.alpha(root.message !== "" ? Theme.red : Theme.accent, 0.2)

                    Text {
                        anchors.centerIn: parent
                        color: root.message !== "" ? Theme.red : Theme.accent
                        font.family: Theme.iconFont
                        font.pixelSize: 16
                        text: Theme.glyph(0xF033E)
                    }
                }

                Row {
                    anchors.left: badge.right
                    anchors.leftMargin: 14
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 6

                    SequentialAnimation on opacity {
                        running: root.busy
                        loops: Animation.Infinite
                        alwaysRunToEnd: true

                        NumberAnimation {
                            to: 0.35
                            duration: 480
                            easing.type: Easing.InOutSine
                        }

                        NumberAnimation {
                            to: 1
                            duration: 480
                            easing.type: Easing.InOutSine
                        }
                    }

                    Repeater {
                        model: Math.min(input.length, 20)

                        Rectangle {
                            width: 7
                            height: 7
                            radius: 3.5
                            color: Theme.text

                            NumberAnimation on scale {
                                from: 0
                                to: 1
                                duration: 200
                                easing.type: Easing.OutBack
                                easing.overshoot: 2.2
                            }
                        }
                    }
                }

                Text {
                    anchors.left: badge.right
                    anchors.leftMargin: 14
                    anchors.verticalCenter: parent.verticalCenter
                    visible: input.length === 0 && !root.busy
                    color: root.message !== "" ? Theme.red : Qt.rgba(1, 1, 1, 0.5)
                    font.family: Theme.font
                    font.pixelSize: 15
                    text: root.message !== "" ? root.message : "Password"
                }

                Text {
                    anchors.right: parent.right
                    anchors.rightMargin: 20
                    anchors.verticalCenter: parent.verticalCenter
                    color: Theme.text
                    font.family: Theme.iconFont
                    font.pixelSize: 16
                    opacity: input.length > 0 && !root.busy ? 0.75 : 0.3
                    text: Theme.glyph(0xF0311)

                    Behavior on opacity {
                        NumberAnimation {
                            duration: Theme.fast
                        }
                    }
                }

                TextInput {
                    id: input

                    anchors.fill: parent
                    opacity: 0
                    echoMode: TextInput.Password
                    readOnly: root.busy || root.leaving
                    focus: true

                    onTextChanged: if (text !== "")
                        root.message = ""
                    onAccepted: if (text !== "" && !root.busy) {
                        root.busy = true;
                        root.submitted(text);
                    }
                    Keys.onEscapePressed: text = ""
                }
            }
        }

        Row {
            anchors.right: parent.right
            anchors.rightMargin: root.inset + 24
            anchors.bottom: parent.bottom
            anchors.bottomMargin: root.inset + 12

            Digits {
                color: "white"
                text: Qt.formatTime(now.date, "HH") + ":"
            }

            Digits {
                color: Theme.accent
                text: Qt.formatTime(now.date, "mm")
            }
        }

        Row {
            x: root.inset
            anchors.bottom: parent.bottom
            anchors.bottomMargin: root.inset
            spacing: 10

            Round {
                glyph: root.powerOpen ? 0xF0156 : 0xF0425
                onActivated: root.powerOpen = !root.powerOpen
            }

            Repeater {
                model: [
                    {
                        glyph: 0xF04B2,
                        action: "suspend"
                    },
                    {
                        glyph: 0xF0709,
                        action: "reboot"
                    },
                    {
                        glyph: 0xF0425,
                        action: "poweroff"
                    }
                ]

                Round {
                    required property var modelData
                    required property int index

                    glyph: modelData.glyph
                    opacity: root.powerOpen ? 1 : 0
                    visible: opacity > 0
                    scale: root.powerOpen ? 1 : 0.6
                    onActivated: power.exec([Config.systemctl, modelData.action])

                    Behavior on opacity {
                        NumberAnimation {
                            duration: 180 + index * 40
                        }
                    }

                    Behavior on scale {
                        NumberAnimation {
                            duration: 220 + index * 40
                            easing.type: Easing.OutBack
                        }
                    }
                }
            }
        }
    }

    Rectangle {
        anchors.fill: parent
        color: Theme.black
        visible: root.intro === "boot"
        opacity: 1 - root.settled
    }

    Snowflake {
        readonly property point centre: Qt.point(root.width / 2, root.height / 2)
        readonly property point target: {
            auth.x;
            auth.y;
            root.width;
            root.height;
            return avatar.mapToItem(root, avatar.width / 2, avatar.height / 2);
        }
        readonly property real t: root.intro === "boot" ? root.settled : 1

        width: 260 + (38 - 260) * t
        height: width
        x: centre.x + (target.x - centre.x) * t - width / 2
        y: centre.y + (target.y - centre.y) * t - height / 2
        opacity: (root.intro === "boot" ? 1 : root.settled) * (root.leaving ? 0 : 1)

        Behavior on opacity {
            enabled: root.leaving

            NumberAnimation {
                duration: 200
            }
        }
    }

    Process {
        id: power
    }

    SequentialAnimation {
        id: failure

        NumberAnimation {
            target: field
            property: "shake"
            to: -14
            duration: 50
        }

        NumberAnimation {
            target: field
            property: "shake"
            to: 12
            duration: 70
        }

        NumberAnimation {
            target: field
            property: "shake"
            to: -8
            duration: 60
        }

        NumberAnimation {
            target: field
            property: "shake"
            to: 0
            duration: 90
            easing.type: Easing.OutCubic
        }
    }

    SystemClock {
        id: now

        precision: SystemClock.Minutes
    }
}
