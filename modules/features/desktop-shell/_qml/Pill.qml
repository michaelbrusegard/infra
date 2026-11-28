import QtQuick

Item {
    id: root

    required property Backdrop backdrop
    default property alias content: row.data
    property int padding: 12

    implicitWidth: row.implicitWidth + padding * 2
    implicitHeight: Theme.pill

    Behavior on implicitWidth {
        NumberAnimation {
            duration: Theme.smooth
            easing.type: Easing.OutBack
            easing.overshoot: Theme.overshoot
        }
    }

    Glass {
        anchors.fill: parent
        backdrop: root.backdrop
        track: root.x
    }

    Row {
        id: row

        anchors.centerIn: parent
        spacing: 10
    }
}
