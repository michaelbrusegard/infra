import QtQuick

// A thin level you drag, scroll or step with the arrows; `moved` reports
// values between 0 and 1. A handle shows while it is touched. It shows the
// value asked for at once and goes back to following `value` once the change
// has had a moment to land. When not `live`, dragging only previews and
// `committed` reports where it was let go. `step` is what a wheel notch or
// an arrow key moves.
Item {
    id: root

    property real value: 0
    property real asked: -1
    property bool live: true
    property bool enabled: true
    property real step: 0.03

    readonly property real shown: Math.max(0, Math.min(1, asked >= 0 ? asked : value))
    readonly property bool touched: drag.pressed || drag.containsMouse || activeFocus

    signal moved(real value)
    signal committed(real value)

    function move(level, commit) {
        root.asked = Math.max(0, Math.min(1, level));
        root.moved(root.asked);
        if (commit && !root.live)
            root.committed(root.asked);
        settle.restart();
    }

    implicitHeight: 20

    activeFocusOnTab: enabled
    Keys.onLeftPressed: root.move(root.shown - root.step, true)
    Keys.onRightPressed: root.move(root.shown + root.step, true)

    Timer {
        id: settle

        interval: 1200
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
        enabled: root.enabled
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onPressed: mouse => root.move((mouse.x - track.x) / track.width, false)
        onPositionChanged: mouse => {
            if (pressed)
                root.move((mouse.x - track.x) / track.width, false);
        }
        onReleased: root.move(root.shown, true)
        onWheel: wheel => root.move(root.shown + (wheel.angleDelta.y > 0 ? root.step : -root.step), true)
    }
}
