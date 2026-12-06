import QtQuick

// A Flickable that scrolls at the platform's pace: touchpads move the
// content by exactly the pixels they report, and a wheel step moves a
// line's worth with a short glide.
Flickable {
    id: root

    property real aim: 0

    function clamp(y) {
        return Math.max(0, Math.min(Math.max(0, contentHeight - height), y));
    }

    clip: true
    boundsBehavior: Flickable.StopAtBounds

    // A control reached with the keyboard scrolls into view, and stays there
    // while rows above it grow or shrink.
    function reveal() {
        const item = root.Window.window?.activeFocusItem;
        let up = item;
        while (up && up !== root.contentItem)
            up = up.parent;
        if (!up)
            return;
        const top = item.mapToItem(root.contentItem, 0, 0).y;
        if (top < root.contentY)
            root.contentY = root.clamp(top);
        else if (top + item.height > root.contentY + root.height)
            root.contentY = root.clamp(top + item.height - root.height);
        else
            return;
        glide.stop();
        root.aim = root.contentY;
    }

    onContentHeightChanged: reveal()

    Connections {
        target: root.Window.window

        function onActiveFocusItemChanged() {
            root.reveal();
        }
    }

    NumberAnimation {
        id: glide

        target: root
        property: "contentY"
        duration: 160
        easing.type: Easing.OutCubic
    }

    WheelHandler {
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
        onWheel: event => {
            if (event.pixelDelta.y !== 0) {
                glide.stop();
                root.contentY = root.clamp(root.contentY - event.pixelDelta.y);
                root.aim = root.contentY;
                return;
            }
            if (!glide.running)
                root.aim = root.contentY;
            root.aim = root.clamp(root.aim - event.angleDelta.y / 120 * 64);
            glide.to = root.aim;
            glide.restart();
        }
    }
}
