import QtQuick

// Fades `target` in or out in the bar's rhythm: out quickly, and in only
// after a beat, so the outgoing view has gone before the next arrives.
QtObject {
    id: root

    required property Item target
    property bool shown: false
    property int delay: Theme.fadeGap

    property SequentialAnimation enter: SequentialAnimation {
        PauseAnimation {
            duration: root.delay
        }

        NumberAnimation {
            target: root.target
            property: "opacity"
            to: 1
            duration: Theme.fadeIn
            easing.type: Easing.OutCubic
        }
    }

    property NumberAnimation leave: NumberAnimation {
        target: root.target
        property: "opacity"
        to: 0
        duration: Theme.fadeOut
        easing.type: Easing.OutQuad
    }

    Component.onCompleted: if (shown)
        enter.restart()

    onShownChanged: {
        if (shown) {
            leave.stop();
            enter.restart();
        } else {
            enter.stop();
            leave.restart();
        }
    }
}
