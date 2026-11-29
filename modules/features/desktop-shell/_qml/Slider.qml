import QtQuick

// A thin level you drag, scroll or step with the arrows; `moved` reports
// values between 0 and 1. A handle shows while it is touched. It shows the
// value asked for at once and goes back to following `value` once the change
// has had a moment to land.
Item {
    id: root

    property real value: 0
    property real asked: -1

    readonly property real shown: Math.max(0, Math.min(1, asked >= 0 ? asked : value))
    readonly property bool touched: drag.pressed || drag.containsMouse || activeFocus

    signal moved(real value)

    function move(level) {
        root.asked = Math.max(0, Math.min(1, level));
        root.moved(root.asked);
        settle.restart();
    }

    implicitHeight: 20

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
        id: track

        anchors.verticalCenter: parent.verticalCenter
        x: 6
        width: parent.width - 12
        height: root.touched ? 5 : 4
        radius: height / 2
        color: Theme.track

        Behavior on height {
            NumberAnimation {
                duration: Theme.fast
            }
        }

        Rectangle {
            id: fill

            width: track.width * root.shown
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
    }

    Rectangle {
        anchors.verticalCenter: parent.verticalCenter
        x: track.x + fill.width - width / 2
        width: 14
        height: 14
        radius: 7
        color: Theme.text
        border.width: root.activeFocus ? 2 : 0
        border.color: Theme.accent
        opacity: root.touched ? 1 : 0
        scale: root.touched ? 1 : 0.4

        Behavior on opacity {
            Fade {}
        }

        Behavior on scale {
            Spring {
                quick: true
            }
        }
    }

    MouseArea {
        id: drag

        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onPressed: mouse => root.move((mouse.x - track.x) / track.width)
        onPositionChanged: mouse => {
            if (pressed)
                root.move((mouse.x - track.x) / track.width);
        }
        onReleased: settle.restart()
        onWheel: wheel => root.move(root.shown + (wheel.angleDelta.y > 0 ? 0.03 : -0.03))
    }
}
