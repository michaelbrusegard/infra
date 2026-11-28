import QtQuick

Rectangle {
    id: root

    default property alias content: row.data
    property int padding: 12

    implicitWidth: row.implicitWidth + padding * 2
    implicitHeight: Theme.pill
    radius: height / 2
    color: Theme.black
    border.width: 1
    border.color: Theme.line

    Behavior on implicitWidth {
        NumberAnimation {
            duration: Theme.smooth
            easing.type: Easing.OutBack
            easing.overshoot: Theme.overshoot
        }
    }

    Row {
        id: row

        anchors.centerIn: parent
        spacing: 10
    }
}
