import QtQuick

// A rounded bar you drag, scroll or step with the arrows; `moved` reports
// values between 0 and 1. It shows the value asked for at once and goes back
// to following `value` once the change has had a moment to land.
Rectangle {
    id: root

    property real value: 0
    property int glyph: 0
    property real asked: -1

    readonly property real shown: Math.max(0, Math.min(1, asked >= 0 ? asked : value))

    signal moved(real value)

    function move(level) {
        root.asked = Math.max(0, Math.min(1, level));
        root.moved(root.asked);
        settle.restart();
    }

    height: 30
    radius: 15
    color: Theme.track
    clip: true

    activeFocusOnTab: true
    Keys.onLeftPressed: root.move(root.shown - 0.05)
    Keys.onRightPressed: root.move(root.shown + 0.05)

    Timer {
        id: settle

        interval: 600
        onTriggered: if (!drag.pressed)
            root.asked = -1
    }

    Rectangle {
        width: Math.max(root.height, root.width * root.shown)
        height: parent.height
        radius: parent.radius
        color: Theme.text

        Behavior on width {
            enabled: !drag.pressed

            Spring {
                quick: true
            }
        }
    }

    Glyph {
        anchors.left: parent.left
        anchors.leftMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        visible: root.glyph !== 0
        color: Theme.black
        font.pixelSize: 15
        code: root.glyph
    }

    MouseArea {
        id: drag

        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onPressed: mouse => root.move(mouse.x / width)
        onPositionChanged: mouse => {
            if (pressed)
                root.move(mouse.x / width);
        }
        onReleased: settle.restart()
        onWheel: wheel => root.move(root.shown + (wheel.angleDelta.y > 0 ? 0.03 : -0.03))
    }

    Rectangle {
        anchors.fill: parent
        radius: parent.radius
        color: "transparent"
        border.width: root.activeFocus ? 1 : 0
        border.color: Theme.focusRing
    }
}
