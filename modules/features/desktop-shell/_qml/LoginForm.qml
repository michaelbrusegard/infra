import QtQuick
import Quickshell

// The lock screen and the greeter. "boot" picks up where the boot splash left
// off: the snowflake starts centred on black and settles above the clock as
// the wallpaper comes up. "lock" fades in over the desktop.
Item {
    id: root

    property string intro: "lock"
    property bool leaving: false
    property bool busy: false
    property string message: ""
    property real progress: 0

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

    Backdrop {
        id: backdrop

        anchors.fill: parent
        capture: true
        scale: root.leaving ? 1.04 : 1 + 0.05 * (1 - root.settled)
        opacity: root.intro === "boot" ? root.settled : 1

        Behavior on scale {
            enabled: root.leaving

            NumberAnimation {
                duration: 320
                easing.type: Easing.InCubic
            }
        }
    }

    ShaderEffect {
        anchors.fill: parent
        opacity: root.settled

        property size itemSize: Qt.size(width, height)
        property point centre: Qt.point(width / 2, column.y + column.height * 0.45)
        property size reach: Qt.size(Math.max(width * 0.42, 560), Math.max(height * 0.5, 420))
        property real inner: 0.68
        property real outer: 0.18

        fragmentShader: "shaders/vignette.frag.qsb"
    }

    Item {
        id: stage

        anchors.fill: parent
        opacity: root.leaving ? 0 : 1

        Behavior on opacity {
            NumberAnimation {
                duration: 260
                easing.type: Easing.OutCubic
            }
        }

        Column {
            id: column

            x: (root.width - width) / 2
            y: root.height * 0.5 - height * 0.42 + (root.leaving ? -16 : 0)
            width: 360
            spacing: 0

            Behavior on y {
                NumberAnimation {
                    duration: 260
                    easing.type: Easing.OutCubic
                }
            }

            Item {
                id: slot

                anchors.horizontalCenter: parent.horizontalCenter
                width: 104
                height: 104
            }

            Item {
                width: 1
                height: 18
            }

            Column {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: 2
                opacity: Math.max(0, root.settled * 1.6 - 0.6)
                transform: Translate {
                    y: 10 * (1 - root.settled)
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 68
                    font.weight: Font.DemiBold
                    font.letterSpacing: -1.5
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
            }

            Item {
                width: 1
                height: 34
            }

            Item {
                id: field

                property real shake: 0

                anchors.horizontalCenter: parent.horizontalCenter
                anchors.horizontalCenterOffset: shake
                width: 320
                height: 52
                opacity: Math.max(0, root.settled * 2 - 1)
                transform: Translate {
                    y: 14 * (1 - root.settled)
                }

                Glass {
                    anchors.fill: parent
                    backdrop: backdrop
                    track: [field.shake, column.y, root.settled]
                    darkness: 0.7
                    thickness: 9
                    bezel: 16
                    shadow: 0.35
                    shine: input.activeFocus ? 0.75 : 0.45
                    rimColor: root.message !== "" ? Theme.red : "white"
                }

                Row {
                    id: dots

                    anchors.centerIn: parent
                    spacing: 7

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
                        model: Math.min(input.length, 18)

                        Rectangle {
                            width: 8
                            height: 8
                            radius: 4
                            color: Theme.text

                            NumberAnimation on scale {
                                from: 0
                                to: 1
                                duration: 220
                                easing.type: Easing.OutBack
                                easing.overshoot: 2.2
                            }
                        }
                    }
                }

                Text {
                    anchors.centerIn: parent
                    visible: input.length === 0 && !root.busy
                    color: Qt.rgba(1, 1, 1, 0.5)
                    font.family: Theme.font
                    font.pixelSize: 14
                    text: "Password"
                }

                Text {
                    anchors.right: parent.right
                    anchors.rightMargin: 16
                    anchors.verticalCenter: parent.verticalCenter
                    color: Theme.text
                    font.family: Theme.iconFont
                    font.pixelSize: 15
                    opacity: input.length > 0 && !root.busy ? 0.8 : 0
                    text: Theme.glyph(0xF0054)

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

            Item {
                width: 1
                height: 14
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                opacity: Math.max(0, root.settled * 2 - 1)
                color: root.message !== "" ? Theme.red : Qt.rgba(1, 1, 1, 0.55)
                font.family: Theme.mono
                font.pixelSize: 13
                text: root.message !== "" ? root.message.toLowerCase() : Config.user + "@" + Config.host

                Behavior on color {
                    ColorAnimation {
                        duration: Theme.fast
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
            column.x;
            column.y;
            root.width;
            root.height;
            return slot.mapToItem(root, slot.width / 2, slot.height / 2);
        }
        readonly property real start: root.intro === "boot" ? 0 : 1
        readonly property real t: start + (1 - start) * root.settled

        width: 260 + (slot.width - 260) * t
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
