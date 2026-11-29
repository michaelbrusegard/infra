import QtQuick

// A rounded bar you drag or scroll; `moved` reports values between 0 and 1.
Rectangle {
    id: root

    property real value: 0
    property int glyph

    signal moved(real value)

    height: 32
    radius: 16
    color: Qt.rgba(1, 1, 1, 0.08)
    border.width: activeFocus ? 1 : 0
    border.color: Theme.focusRing
    clip: true

    activeFocusOnTab: true
    Keys.onLeftPressed: root.moved(Math.max(0, root.value - 0.05))
    Keys.onRightPressed: root.moved(Math.min(1, root.value + 0.05))

    Rectangle {
        width: Math.max(root.height, root.width * Math.max(0, Math.min(1, root.value)))
        height: parent.height
        radius: parent.radius
        color: Theme.text

        Behavior on width {
            enabled: !drag.pressed

            NumberAnimation {
                duration: Theme.fast
                easing.type: Easing.OutCubic
            }
        }
    }

    Text {
        anchors.left: parent.left
        anchors.leftMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        color: Theme.black
        font.family: Theme.iconFont
        font.pixelSize: 15
        text: Theme.glyph(root.glyph)
    }

    MouseArea {
        id: drag

        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onPressed: mouse => root.moved(mouse.x / width)
        onPositionChanged: mouse => {
            if (pressed)
                root.moved(Math.max(0, Math.min(1, mouse.x / width)));
        }
        onWheel: wheel => root.moved(Math.max(0, Math.min(1, root.value + (wheel.angleDelta.y > 0 ? 0.03 : -0.03))))
    }
}
