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
