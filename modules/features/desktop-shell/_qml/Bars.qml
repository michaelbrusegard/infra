import QtQuick

Row {
    id: root

    property bool playing: false

    spacing: 2
    height: 12

    Repeater {
        model: [520, 380, 610]

        Rectangle {
            id: bar

            required property int modelData

            anchors.bottom: parent.bottom
            width: 2.5
            radius: 1.25
            height: 4
            color: Theme.text

            SequentialAnimation on height {
                running: root.playing
                loops: Animation.Infinite

                NumberAnimation {
                    to: 12
                    duration: bar.modelData
                    easing.type: Easing.InOutSine
                }

                NumberAnimation {
                    to: 4
                    duration: bar.modelData
                    easing.type: Easing.InOutSine
                }
            }
        }
    }
}
