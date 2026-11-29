import QtQuick

// A black dropdown under the bar that springs open from its top right corner
// and follows its content's height as sections expand. The outer item keeps
// the unscaled bounds, which is what the bar's input mask reads.
Item {
    id: root

    property bool open: false
    default property alias content: holder.data

    width: holder.implicitWidth + 32
    height: holder.implicitHeight + 32
    visible: root.open || card.opacity > 0

    Behavior on height {
        NumberAnimation {
            duration: 260
            easing.type: Easing.OutCubic
        }
    }

    Rectangle {
        id: card

        anchors.fill: parent
        radius: 22
        color: Theme.black
        border.width: 1
        border.color: Theme.line
        clip: true
        opacity: root.open ? 1 : 0
        scale: root.open ? 1 : 0.94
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

        Item {
            id: holder

            x: 16
            y: 16
            implicitWidth: childrenRect.width
            implicitHeight: childrenRect.height
        }
    }
}
