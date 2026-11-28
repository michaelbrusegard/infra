import QtQuick

// A black dropdown under the bar that springs open from its top right corner
// and follows its content's height as sections expand.
Rectangle {
    id: root

    property bool open: false
    default property alias content: holder.data

    width: holder.implicitWidth + 32
    height: holder.implicitHeight + 32
    radius: 22
    color: Theme.black
    border.width: 1
    border.color: Theme.line
    clip: true
    opacity: open ? 1 : 0
    visible: opacity > 0
    scale: open ? 1 : 0.94
    transformOrigin: Item.TopRight

    Behavior on opacity {
        NumberAnimation {
            duration: 180
            easing.type: Easing.OutCubic
        }
    }

    Behavior on scale {
        NumberAnimation {
            duration: Theme.smooth
            easing.type: Easing.OutBack
            easing.overshoot: Theme.overshoot
        }
    }

    Behavior on height {
        NumberAnimation {
            duration: 260
            easing.type: Easing.OutCubic
        }
    }

    Item {
        id: holder

        x: 16
        y: 16
        implicitWidth: childrenRect.width
        implicitHeight: childrenRect.height
    }
}
