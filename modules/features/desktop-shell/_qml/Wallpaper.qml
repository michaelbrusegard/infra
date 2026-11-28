import QtQuick
import Quickshell
import Quickshell.Wayland

PanelWindow {
    required property ShellScreen modelData

    screen: modelData
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusionMode: ExclusionMode.Ignore
    color: Theme.black

    WlrLayershell.layer: WlrLayer.Background
    WlrLayershell.namespace: "desktop-shell-wallpaper"

    Backdrop {
        anchors.fill: parent
    }
}
