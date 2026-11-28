import QtQuick
import Quickshell
import Quickshell.Wayland

// Fades the lock background in over the desktop before the session locks, and
// out again after it unlocks; while locked it sits unseen under the lock.
PanelWindow {
    id: root

    required property ShellScreen modelData
    property real level: 0
    property bool grabKeys: false

    screen: modelData
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    visible: level > 0

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "desktop-shell-shutter"
    // Keys typed while it fades in must not reach the windows it is covering.
    WlrLayershell.keyboardFocus: grabKeys ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    LockBackground {
        anchors.fill: parent
        opacity: root.level
        scale: 1 + 0.04 * (1 - root.level)
    }
}
