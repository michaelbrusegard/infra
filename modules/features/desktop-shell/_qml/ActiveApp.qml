import QtQuick
import Quickshell
import Quickshell.Wayland

Row {
    id: root

    readonly property Toplevel window: ToplevelManager.activeToplevel
    readonly property DesktopEntry entry: window ? DesktopEntries.heuristicLookup(window.appId) : null

    anchors.verticalCenter: parent?.verticalCenter
    spacing: 8
    visible: window !== null

    Image {
        anchors.verticalCenter: parent.verticalCenter
        width: 16
        height: 16
        sourceSize.width: 32
        sourceSize.height: 32
        source: root.entry ? Quickshell.iconPath(root.entry.icon, true) : ""
        visible: status === Image.Ready
    }

    Text {
        anchors.verticalCenter: parent.verticalCenter
        width: Math.min(implicitWidth, 320)
        elide: Text.ElideRight
        color: Theme.text
        font.family: Theme.font
        font.pixelSize: 13
        font.weight: Font.Medium
        text: root.entry?.name ?? root.window?.appId ?? ""
    }
}
