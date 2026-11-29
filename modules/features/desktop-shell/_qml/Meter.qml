import QtQuick

// A thin level, 0 to 1.
Rectangle {
    id: root

    property real value: 0
    property color tint: Theme.text

    implicitHeight: 3
    radius: height / 2
    color: Theme.track

    Rectangle {
        width: parent.width * Math.max(0, Math.min(1, root.value))
        height: parent.height
        radius: parent.radius
        color: root.tint

        Behavior on width {
            Spring {
                quick: true
            }
        }
    }
}
