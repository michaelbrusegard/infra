import QtQuick
import Quickshell

Item {
    id: root

    property bool busy: false
    property string message: ""

    signal submitted(string secret)

    function fail(text) {
        root.message = text;
        root.busy = false;
        input.text = "";
        shake.restart();
    }

    function reset() {
        root.message = "";
        root.busy = false;
        input.text = "";
        input.forceActiveFocus();
    }

    Component.onCompleted: input.forceActiveFocus()

    Column {
        id: column

        anchors.centerIn: parent
        anchors.verticalCenterOffset: -parent.height * 0.08
        spacing: 6

        Text {
            id: clock

            anchors.horizontalCenter: parent.horizontalCenter
            color: Theme.text
            font.family: Theme.font
            font.pixelSize: 104
            font.weight: Font.Light
            font.letterSpacing: -2
            text: Qt.formatTime(now.date, "HH:mm")
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            color: Theme.subtext
            font.family: Theme.font
            font.pixelSize: 18
            text: Qt.formatDate(now.date, "dddd d MMMM")
        }

        Item {
            width: 1
            height: 56
        }

        Rectangle {
            id: field

            anchors.horizontalCenter: parent.horizontalCenter
            width: 280
            height: 44
            radius: height / 2
            color: Qt.rgba(0, 0, 0, 0.55)
            border.width: 1
            border.color: input.activeFocus ? Qt.rgba(1, 1, 1, 0.22) : Theme.line

            Behavior on border.color {
                ColorAnimation {
                    duration: Theme.fast
                }
            }

            SequentialAnimation on opacity {
                running: root.busy
                loops: Animation.Infinite
                alwaysRunToEnd: true

                NumberAnimation {
                    to: 0.55
                    duration: 520
                    easing.type: Easing.InOutSine
                }

                NumberAnimation {
                    to: 1
                    duration: 520
                    easing.type: Easing.InOutSine
                }
            }

            TextInput {
                id: input

                anchors.fill: parent
                anchors.leftMargin: 20
                anchors.rightMargin: 20
                verticalAlignment: TextInput.AlignVCenter
                horizontalAlignment: TextInput.AlignHCenter
                echoMode: TextInput.Password
                passwordCharacter: "•"
                passwordMaskDelay: 0
                color: Theme.text
                selectionColor: Theme.accent
                font.family: Theme.font
                font.pixelSize: 18
                font.letterSpacing: 3
                readOnly: root.busy
                focus: true
                clip: true

                onTextChanged: if (text !== "")
                    root.message = ""
                onAccepted: if (text !== "" && !root.busy) {
                    root.busy = true;
                    root.submitted(text);
                }
            }

            Text {
                anchors.centerIn: parent
                visible: input.text === "" && !root.busy
                color: Theme.muted
                font.family: Theme.font
                font.pixelSize: 15
                text: "Password"
            }
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            height: 24
            verticalAlignment: Text.AlignVCenter
            color: Theme.red
            font.family: Theme.font
            font.pixelSize: 14
            opacity: root.message === "" ? 0 : 1
            text: root.message

            Behavior on opacity {
                NumberAnimation {
                    duration: Theme.fast
                }
            }
        }
    }

    SequentialAnimation {
        id: shake

        NumberAnimation {
            target: field
            property: "anchors.horizontalCenterOffset"
            to: -14
            duration: 50
        }

        NumberAnimation {
            target: field
            property: "anchors.horizontalCenterOffset"
            to: 12
            duration: 70
        }

        NumberAnimation {
            target: field
            property: "anchors.horizontalCenterOffset"
            to: -8
            duration: 60
        }

        NumberAnimation {
            target: field
            property: "anchors.horizontalCenterOffset"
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
