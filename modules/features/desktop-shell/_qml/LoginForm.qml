import QtQuick
import Quickshell
import Quickshell.Io

// The lock screen and the greeter. The wallpaper fades into OLED black at the
// bottom, where the clock, the date and a black password pill sit, styled like
// the bar. "boot" picks up where the boot splash left off: the snowflake starts
// centred on black and fades as the wallpaper comes up.
Item {
    id: root

    property string intro: "lock"
    property bool leaving: false
    property bool busy: false
    property string message: ""
    property real progress: 0
    property bool powerOpen: false
    property string armed: ""

    onPowerOpenChanged: root.armed = ""

    readonly property real settled: Math.max(0, Math.min(1, progress))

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
            duration: root.intro === "boot" ? 1100 : 520
            easing.type: Easing.OutCubic
        }
    }

    component Pill: Rectangle {
        radius: height / 2
        color: Theme.black
        border.width: 1
        border.color: Theme.line

        Behavior on border.color {
            ColorAnimation {
                duration: Theme.fast
            }
        }
    }

    LockBackground {
        anchors.fill: parent
        opacity: root.intro === "boot" ? root.settled : 1
    }

    Item {
        anchors.fill: parent
        opacity: root.settled * (root.leaving ? 0 : 1)

        Behavior on opacity {
            enabled: root.leaving

            NumberAnimation {
                duration: 240
                easing.type: Easing.OutCubic
            }
        }

        Column {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Math.round(root.height * 0.09) - (1 - root.settled) * 24 - (root.leaving ? 12 : 0)
            spacing: 0

            Behavior on anchors.bottomMargin {
                enabled: root.leaving

                NumberAnimation {
                    duration: 240
                    easing.type: Easing.OutCubic
                }
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                color: "white"
                font.family: Theme.font
                font.pixelSize: 84
                font.weight: Font.Medium
                font.letterSpacing: -2
                font.features: {
                    "tnum": 1
                }
                text: Qt.formatTime(now.date, "HH:mm")
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                color: Theme.subtext
                font.family: Theme.font
                font.pixelSize: 16
                text: Qt.formatDate(now.date, "dddd d MMMM")
            }

            Item {
                width: 1
                height: 32
            }

            Pill {
                id: field

                property real shake: 0

                anchors.horizontalCenter: parent.horizontalCenter
                anchors.horizontalCenterOffset: shake
                width: 280
                height: 44
                border.color: root.message !== "" ? Theme.red : input.activeFocus ? Qt.rgba(1, 1, 1, 0.18) : Theme.line

                Row {
                    anchors.centerIn: parent
                    spacing: 6

                    SequentialAnimation on opacity {
                        running: root.busy
                        loops: Animation.Infinite
                        alwaysRunToEnd: true

                        NumberAnimation {
                            to: 0.3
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
                            width: 6
                            height: 6
                            radius: 3
                            color: Theme.text

                            NumberAnimation on scale {
                                from: 0
                                to: 1
                                duration: 180
                                easing.type: Easing.OutBack
                                easing.overshoot: 2
                            }
                        }
                    }
                }

                Text {
                    anchors.centerIn: parent
                    visible: input.length === 0 && !root.busy
                    color: Theme.muted
                    font.family: Theme.font
                    font.pixelSize: 14
                    text: "Password"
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

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                height: 30
                verticalAlignment: Text.AlignBottom
                color: Theme.red
                font.family: Theme.font
                font.pixelSize: 13
                opacity: root.message !== "" ? 1 : 0
                text: root.message

                Behavior on opacity {
                    NumberAnimation {
                        duration: Theme.fast
                    }
                }
            }
        }

        Pill {
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: 32
            width: power.implicitWidth + 12
            height: 36

            Behavior on width {
                NumberAnimation {
                    duration: Theme.smooth
                    easing.type: Easing.OutBack
                    easing.overshoot: Theme.overshoot
                }
            }

            Row {
                id: power

                anchors.right: parent.right
                anchors.rightMargin: 6
                anchors.verticalCenter: parent.verticalCenter
                spacing: 2

                Repeater {
                    model: root.powerOpen ? [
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
                        },
                        {
                            glyph: 0xF0156,
                            action: ""
                        }
                    ] : [
                        {
                            glyph: 0xF0425,
                            action: ""
                        }
                    ]

                    Rectangle {
                        id: button

                        required property var modelData
                        readonly property bool armed: root.armed !== "" && root.armed === modelData.action

                        width: 28
                        height: 28
                        radius: 14
                        color: armed ? Qt.alpha(Theme.red, 0.25) : hover.hovered ? Qt.rgba(1, 1, 1, 0.12) : "transparent"

                        Behavior on color {
                            ColorAnimation {
                                duration: Theme.fast
                            }
                        }

                        Text {
                            anchors.centerIn: parent
                            color: button.armed ? Theme.red : Theme.subtext
                            font.family: Theme.iconFont
                            font.pixelSize: 15
                            text: Theme.glyph(button.modelData.glyph)
                        }

                        HoverHandler {
                            id: hover

                            cursorShape: Qt.PointingHandCursor
                        }

                        TapHandler {
                            onTapped: {
                                const action = button.modelData.action;
                                if (action === "")
                                    root.powerOpen = !root.powerOpen;
                                else if (action === "suspend" || button.armed)
                                    runner.exec([Config.systemctl, action]);
                                else {
                                    root.armed = action;
                                    disarm.restart();
                                }
                            }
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

    // The boot splash's 2x logo, drawn at one image pixel per screen pixel on
    // a 2x screen so it lines up with where Plymouth left it.
    Image {
        anchors.centerIn: parent
        visible: root.intro === "boot"
        source: "file://" + Config.snowflake
        width: implicitWidth / 2
        height: implicitHeight / 2
        smooth: true
        mipmap: true
        scale: 1 - 0.15 * root.settled
        opacity: 1 - root.settled
    }

    Process {
        id: runner
    }

    // Restart and power off need a second click within three seconds.
    Timer {
        id: disarm

        interval: 3000
        onTriggered: root.armed = ""
    }

    SequentialAnimation {
        id: failure

        NumberAnimation {
            target: field
            property: "shake"
            to: -12
            duration: 50
        }

        NumberAnimation {
            target: field
            property: "shake"
            to: 10
            duration: 70
        }

        NumberAnimation {
            target: field
            property: "shake"
            to: -6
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
